#!/bin/bash
set -euo pipefail
export LANG=en_US.UTF-8
mkdir -p results
unzip -q movit-ios.zip -d release
(cd release && shasum -a 256 -c SHA256SUMS >/dev/null)
# The App Store handoff contains release files only. Recreate the one-line
# Capacitor debug config in the disposable simulator checkout.
echo 'CAPACITOR_DEBUG = true' > release/debug.xcconfig
device="$(xcrun simctl list devices available -j | python3 -c 'import json,sys; groups=json.load(sys.stdin)["devices"]; print(next(d["udid"] for k in groups if ".iOS-26-2" in k for d in groups[k] if d["name"]=="iPhone 17 Pro" and d["isAvailable"]))')"
xcrun simctl boot "$device" || xcrun simctl list devices booted | grep -F "$device"
xcrun simctl bootstatus "$device" -b
xcrun simctl list devices booted
python3 - <<'PY'
import pathlib,json
root=pathlib.Path('release/App/App/public')
p=root/'index.html'
html=p.read_text()
# Keep the signed production files on disk unchanged outside this QA copy.
assert '<script src="./theme-init.js">' in html
p.write_text(html.replace('<script src="./theme-init.js">','<script src="./fixture.js"></script><script src="./theme-init.js">').replace('https://movit.jinsimwoo-crew.workers.dev','https://127.0.0.1:19373'))
(root/'fixture.js').write_bytes(pathlib.Path('fixture.js').read_bytes())
items=[]
for i,(size,price) in enumerate([(100,1100),(300,2900),(600,4900),(1500,10900),(3500,23900),(7500,49900)]):
    items.append({"displayPrice":str(price),"familyShareable":False,"internalID":str(420050+i),"localizations":[{"description":"Local Xcode simulation","displayName":"MOViT Test "+str(size),"locale":"en_US"},{"description":"테스트","displayName":"MOViT Test "+str(size),"locale":"ko_KR"}],"productID":"com.motionlab.mobile.tokens."+str(size),"referenceName":"Tokens "+str(size),"type":"Consumable"})
catalog={"identifier":"D5841769","nonRenewingSubscriptions":[],"products":items,"settings":{"_failTransactionsEnabled":False,"_locale":"en_US","_storefront":"KOR","_storeKitErrors":[]},"subscriptionGroups":[],"version":{"major":3,"minor":0}}
pathlib.Path('release/App/Tokens.storekit').write_text(json.dumps(catalog))
PY
if ! ruby -rxcodeproj -e 'exit'; then gem install xcodeproj -v 1.27.0 --user-install --no-document; fi
ruby -rxcodeproj - <<'RUBY'
project = Xcodeproj::Project.open('release/App/App.xcodeproj')
app = project.targets.find { |t| t.name == 'App' }
tests = project.new_target(:unit_test_bundle, 'SimulatorChecks', :ios, '15.0')
tests.product_name = 'SimulatorChecks'
tests.add_dependency(app)
tests.add_file_references([project.main_group.new_file(File.expand_path('StoreTests.swift'))])
catalog = project.main_group.new_file('Tokens.storekit')
tests.resources_build_phase.add_file_reference(catalog)
app.resources_build_phase.add_file_reference(catalog)
tests.build_configurations.each do |cfg|
  cfg.build_settings.merge!({'GENERATE_INFOPLIST_FILE'=>'YES','SWIFT_VERSION'=>'5.0','PRODUCT_NAME'=>'SimulatorChecks','EXECUTABLE_NAME'=>'SimulatorChecks','PRODUCT_BUNDLE_IDENTIFIER'=>'com.motionlab.simulatorchecks','TEST_HOST'=>'$(BUILT_PRODUCTS_DIR)/App.app/App','BUNDLE_LOADER'=>'$(TEST_HOST)','TARGETED_DEVICE_FAMILY'=>'1,2'})
end
project.save
scheme = Xcodeproj::XCScheme.new
scheme.add_build_target(app)
scheme.add_test_target(tests)
scheme.set_launch_target(app)
scheme.save_as(project.path, 'SimulatorChecks', true)
path='release/App/App.xcodeproj/xcshareddata/xcschemes/SimulatorChecks.xcscheme'
File.write(path,File.read(path).sub('</LaunchAction>','<StoreKitConfigurationFileReference identifier="../../Tokens.storekit"></StoreKitConfigurationFileReference></LaunchAction>'))
RUBY
echo "Compiling isolated iPhone app and Apple StoreKit check"
(
  while sleep 1; do
    container=$(xcrun simctl get_app_container "$device" com.motionlab.mobile data 2>/dev/null) || continue
    if [[ -f "$container/Documents/movit-sheet-ready" ]]; then
      xcrun simctl io "$device" screenshot results/storekit-confirmation.png
      break
    fi
  done
) &
watcher=$!
trap 'kill "$watcher" 2>/dev/null || true' EXIT
set +e
xcodebuild -project release/App/App.xcodeproj -scheme SimulatorChecks -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO ONLY_ACTIVE_ARCH=YES \
  -resultBundlePath "$PWD/results/native.xcresult" -derivedDataPath "$PWD/derived" \
  test 2>&1 | tee results/xcode.log | awk '/Test Case|Testing started|error:|failed|STORE-QA/ {print; fflush()}' | tee results/summary.txt
status=${PIPESTATUS[0]}
set -e
if [[ -d results/native.xcresult ]]; then
  xcrun xcresulttool export attachments --path results/native.xcresult --output-path results/attachments >/dev/null || true
fi
exit "$status"
