// Installed in the local simulator copy only. All business data stays in this process.
(()=>{
 const names=['가볍게','기본 충전','집중 연습','훈련팩','시즌팩','코치팩'];
 const products=[100,300,600,1500,3500,7500].map((seconds,i)=>({id:'pack'+seconds,name:names[i],seconds,price:[1100,2900,4900,10900,23900,49900][i]}));
 const sku=Object.fromEntries(products.map(p=>['com.motionlab.mobile.tokens.'+p.seconds,p.id]));
 const account='d202fe5f-d45a-579b-a371-98023bbca82b';
 const membership={plan:'free',preferred_sport:'snowboard',remaining_seconds:20,products,grants:[],usage:[],payment:'not_configured'};
 const calls=[];
 const waitForCatalog = new Promise(done=>window.qaStart=done);
 window.qaDelivered=0;
 const native=window.Capacitor;
 if(native?.nativePromise){
  const fn=native.nativePromise.bind(native);
  native.nativePromise=(plugin,name,args)=>{
   if(!['NativePurchases','MOViTTokenStore'].includes(plugin))return fn(plugin,name,args);
   calls.push(name);
   return fn(plugin,name,args).then(v=>{calls.push('ok'+(v?.products?.length??''));return v},error=>{calls.push('err-'+String(error?.message).slice(0,70));throw error});
  };
 }
 const saved=window.fetch.bind(window);
 window.fetch=async(url,options={})=>{
  const dest=new URL(url.url||url,location.href);
  if(dest.protocol==='capacitor:'&&!dest.pathname.startsWith('/api/'))return saved(url,options);
  const respond=(x,status=200)=>new Response(JSON.stringify(x),{headers:{'Content-Type':'application/json'},status});
  const path=dest.pathname;
  if(path==='/api/me'){
   await waitForCatalog;
   return respond({id:'11111111111111111111111111111111',role:'customer',name:'Simulator',agreement_required:false});
  }
  if(path==='/api/membership')return respond(membership);
  if(path==='/api/store/catalog'){calls.push('catalog');return respond({products:sku,account,stores:['appstore']});}
  if(path==='/api/store/claim'){
   const payload=JSON.parse(options.body);
   if(!sku[payload.product]||payload.store!=='appstore'||payload.proof?.split('.').length!==3)return respond({detail:'Simulator incomplete'},422);
   calls.push('claim');
   window.qaDelivered++;
   membership.remaining_seconds+=Number(sku[payload.product].slice(4));
   return respond({delivered:true});
  }
  if(['/api/courses','/api/videos','/api/feedback','/api/record-folders','/api/dual-runs'].includes(path))return respond([]);
  if(path==='/api/ksia')return respond({courses:[],media_enabled:false});
  if(path==='/api/health')return respond({ok:true});
  return respond({items:[],groups:[],goals:[],ungrouped:[],providers:[],notes:[]});
 };
 location.hash='#plans';
 window.addEventListener('error',e=>{if(e.message)calls.push('js-error');});
 window.addEventListener('DOMContentLoaded',()=>{
  const info=document.createElement('div');
  info.style.cssText='position:fixed;top:58px;left:12px;font-size:9px;max-width:88vw;z-index:99999;pointer-events:none;line-height:1.05;overflow-wrap:anywhere;background:#fff;color:#000';
  document.body.append(info);
  setInterval(()=>{
   const actions=[...document.querySelectorAll('[data-product]')];
   const line='QA '+actions.filter(b=>!b.disabled).length+' ready '+calls.slice(-14).join(' ')+' '+(document.querySelector('.payment-mode')?.textContent||'');
   if(info.textContent!==line)info.textContent=line;
  },250);
 });
})();
