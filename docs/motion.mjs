/**
 * Recreate the README figure from the two synthetic clips in
 * movit-simulator-tools.zip → ios-qa/fixture.py, pose_result(index).
 * Run with Node.js 18+ from any directory. No app account or packages required.
 */
import { writeFileSync } from 'node:fs';
import { strict as assert } from 'node:assert';

const fps = 12;
const cursor = 24;
const times = Array.from({ length: 36 }, (_, i) => i / fps);

// Camera coordinates. Left hip, knee and ankle correspond to joints 23, 25, 27.
function leg(t, clip) {
  const bend = 0.12 + 0.07 * Math.sin(t * 2.2 + clip);
  return [[-0.15, 0, 0], [-0.17, 0.36, bend], [-0.17, 0.73, 0]];
}

function kneeAngle([hip, knee, ankle]) {
  const u = hip.map((x, i) => x - knee[i]);
  const v = ankle.map((x, i) => x - knee[i]);
  const dot = u.reduce((sum, x, i) => sum + x * v[i], 0);
  const cosine = dot / (Math.hypot(...u) * Math.hypot(...v));
  return Math.acos(Math.max(-1, Math.min(1, cosine))) * 180 / Math.PI;
}

assert.equal(kneeAngle([[0,0,0], [0,1,0], [1,1,0]]), 90);
const practice = times.map(t => kneeAngle(leg(t, 2)));
const reference = times.map(t => kneeAngle(leg(t, 1)));
const blue = '#005BCC', steel = '#59758F', ink = '#102C4A', pale = '#D4E4F3';
const fmt = n => n.toFixed(1);
const body = [];
function text(x, y, s, size, fill = ink, weight = 500, anchor = 'start', spacing = 0) {
  body.push(`<text x="${x}" y="${y}" font-size="${size}" font-weight="${weight}" fill="${fill}" text-anchor="${anchor}" letter-spacing="${spacing}">${s}</text>`);
}
function path(d, stroke, width, style = '') {
  body.push(`<path d="${d}" fill="none" stroke="${stroke}" stroke-width="${width}" ${style}/>`);
}
function dot(x, y, r, color) {
  body.push(`<circle cx="${x}" cy="${y}" r="${r}" stroke="white" stroke-width="3" fill="${color}"/>`);
}

// The leg drawings project depth horizontally and camera Y vertically.
// The chart uses the full 3D vectors, not the projected line segments.
body.push('<rect width="1120" height="438" rx="24" fill="#EFF6FD"/>');
text(42, 48, 'MOViT', 30, blue, 800, 'start', -1);
text(158, 47, 'KNEE ANGLE', 16, ink, 700, 'start', 2);
text(1077, 47, 'SYNTHETIC SESSION    /    12 FPS', 15, steel, 600, 'end', 1.3);
path('M42 72 H1078', pale, 2);
const x = t => 411 + t * 220;
const y = a => 309 - (a - 120) * 3.47;
for (const a of [120,135,150,165]) {
  path(`M411 ${y(a)} H1071`, pale, 1.7);
  text(393, y(a)+6, a+'°', 17, steel, 500, 'end');
}
for (const t of [0,1,2,3]) {
  text(x(t), 344, t+' s', 17, t===2?blue:steel, t===2?700:500, 'middle');
}
path(`M${x(2)} 107 V314`, blue, 1.7, 'stroke-dasharray="4 6"');
text(x(2), 101, '2.00 s', 16, blue, 700, 'middle');
for (const [clip, color, name, origin, angles] of [
  [1, steel, 'Reference', 76, reference], [2, blue, 'Practice', 220, practice]
]) {
  const project = t => leg(t,clip).map(([,v,z])=>[origin+z*310, 116+v*241]);
  for (const frame of [cursor-8,cursor-6,cursor-4,cursor-2]) {
    path('M'+project(times[frame]).map(p=>p.map(fmt).join(' ')).join(' L'),color,3,'opacity="0.14"');
  }
  const joints = project(times[cursor]);
  path('M'+joints.map(p=>p.map(fmt).join(' ')).join(' L'),color,9);
  for (const [i,[a,b]] of joints.entries()) dot(a,b,i===1?10:7,color);
  text(origin+17,343,name,18,color,650,'middle');
  text(origin+17,389,fmt(angles[cursor])+'°',32,color,700,'middle',-0.9);
  path('M'+angles.map((a,i)=>fmt(x(times[i]))+' '+fmt(y(a))).join(' L'),color,4.8,
       clip===1?'stroke-dasharray="9 8"':'');
  dot(x(times[cursor]),y(angles[cursor]),8,color);
  console.log(name, times[cursor].toFixed(2)+' s', fmt(angles[cursor])+'°');
}
for (const [left,name,color] of [[412,'Reference',steel],[638,'Practice',blue]]) {
  path(`M${left} 386 h44`,color,5,color===steel?'stroke-dasharray="9 8"':'');
  text(left+59,392,name,18,color,650);
}
text(1077,392,'36 samples per clip',16,steel,500,'end');
const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="1120" height="438" viewBox="0 0 1120 438" role="img" font-family="Arial, Helvetica, sans-serif" stroke-linejoin="round" stroke-linecap="round">
<title>Left knee angle at 2 seconds for two synthetic clips</title>
<desc>The reference and practice clips have different phases. Each line follows the three-dimensional hip, knee and ankle angle.</desc>
${body.join('\n')}
</svg>\n`;
writeFileSync(new URL('./motion.svg',import.meta.url), svg);
