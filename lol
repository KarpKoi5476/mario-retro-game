<!doctype html>
<html lang="pl">
<head>
<meta charset="utf-8" />
<meta name="viewport" content="width=device-width,initial-scale=1" />
<title>Retro Skok — platformer</title>
<style>
  :root{
    --bg:#1b2630;
    --tile:#f3d06e;
    --tileDark:#d2a54a;
    --player:#66c2ff;
    --accent:#ff7aa2;
    --spike:#222;
    --hud-bg: rgba(10,10,10,0.6);
  }
  html,body{height:100%;margin:0;background:var(--bg);font-family: 'Press Start 2P', monospace, system-ui; color:#fff;}
  #wrap{display:flex;align-items:center;justify-content:center;height:100vh;gap:12px;flex-direction:column}
  canvas{image-rendering:pixelated;border:6px solid #091018;background:linear-gradient(#0d1620,#17232b);box-shadow: 0 20px 40px rgba(0,0,0,0.6);border-radius:6px;}
  .hud{position:fixed;left:12px;top:12px;background:var(--hud-bg);padding:8px 12px;border-radius:8px;font-size:12px}
  .controls{position:fixed;right:12px;top:12px;background:var(--hud-bg);padding:8px 12px;border-radius:8px;font-size:12px;display:flex;gap:8px;align-items:center}
  button{background:var(--accent);border:0;padding:6px 8px;border-radius:6px;color:#111;font-weight:700;cursor:pointer;font-size:12px}
  .small{font-size:11px;opacity:0.9}
  .footer{position:fixed;left:12px;bottom:12px;background:var(--hud-bg);padding:6px 10px;border-radius:8px;font-size:11px}
  .center{position:fixed;left:50%;top:50%;transform:translate(-50%,-50%);background:#fff9;border-radius:8px;padding:12px 16px;color:#08111a;display:none}
  a.link{color:#8ef; text-decoration:none; font-weight:700}
</style>
</head>
<body>
<div id="wrap">
  <canvas id="game"></canvas>
</div>

<div class="hud" id="hud">Punkty: 0 &nbsp; Życia: 3 &nbsp; Najlepszy: 0</div>
<div class="controls">
  <button id="pauseBtn">Pauza (P)</button>
  <button id="restartBtn">Restart (R)</button>
  <button id="clearBtn">Wyczyść zapis</button>
  <div class="small" style="margin-left:6px">Sterowanie: ← → ↑ spacja</div>
</div>
<div class="footer small">Brak limitu czasu — styl: RETRO 8-bit</div>

<div class="center" id="centerMsg"></div>

<script>
/* Retro Skok — single-file platformer
   - Pixel look (image-rendering: pixelated)
   - WebAudio chiptune FX
   - localStorage save (score, lives, best)
*/

const CANVAS_PIXEL_W = 480; // internal pixel width (for pixel look)
const CANVAS_PIXEL_H = 270;

const canvas = document.getElementById('game');
const ctx = canvas.getContext('2d');

function setupCanvas(){
  // scale canvas visually to fit window but keep integer scale for pixel art
  const maxW = Math.min(window.innerWidth - 40, 960);
  const maxH = Math.min(window.innerHeight - 120, 540);
  // choose integer scale so pixels stay crisp
  let scale = Math.floor(Math.min(maxW / CANVAS_PIXEL_W, maxH / CANVAS_PIXEL_H));
  if(scale < 1) scale = 1;
  canvas.width = CANVAS_PIXEL_W;
  canvas.height = CANVAS_PIXEL_H;
  canvas.style.width = (CANVAS_PIXEL_W * scale) + 'px';
  canvas.style.height = (CANVAS_PIXEL_H * scale) + 'px';
  // pixelated look
  ctx.imageSmoothingEnabled = false;
}
window.addEventListener('resize', setupCanvas);
setupCanvas();

/* ---------- AUDIO (WebAudio) ---------- */
let audioCtx = null;
function ensureAudio(){
  if(audioCtx) return;
  audioCtx = new (window.AudioContext || window.webkitAudioContext)();
}
function playBeep({freq=440, type='square', dur=0.12, vol=0.18, bend=0} = {}){
  ensureAudio();
  const now = audioCtx.currentTime;
  const o = audioCtx.createOscillator();
  const g = audioCtx.createGain();
  o.type = type;
  o.frequency.setValueAtTime(freq, now);
  if(bend) o.frequency.exponentialRampToValueAtTime(Math.max(20,freq * Math.pow(0.5, bend)), now + dur);
  g.gain.setValueAtTime(vol, now);
  g.gain.exponentialRampToValueAtTime(0.001, now + dur);
  o.connect(g); g.connect(audioCtx.destination);
  o.start(now); o.stop(now + dur + 0.02);
}
function playNoise({dur=0.15, vol=0.2} = {}){
  ensureAudio();
  const nBuf = audioCtx.createBuffer(1, audioCtx.sampleRate * dur, audioCtx.sampleRate);
  const data = nBuf.getChannelData(0);
  for(let i=0;i<data.length;i++) data[i] = (Math.random()*2-1) * (1 - i/data.length);
  const src = audioCtx.createBufferSource();
  src.buffer = nBuf;
  const g = audioCtx.createGain();
  g.gain.setValueAtTime(vol, audioCtx.currentTime);
  g.gain.exponentialRampToValueAtTime(0.001, audioCtx.currentTime + dur);
  src.connect(g); g.connect(audioCtx.destination);
  src.start();
}

/* ---------- GAME STATE & CONFIG ---------- */
const cfg = {
  gravity: 1400,
  jumpSpeed: 560,
  moveSpeed: 160,
  platformMinW: 48,
  platformMaxW: 140,
  spawnGapMin: 48,
  spawnGapMax: 160,
  spikeChance: 0.22,
  cameraLead: 110
};

let state = {
  running: true,
  paused: false,
  score: 0,
  lives: 3,
  best: 0
};

let player, platforms, spikes, particles, cameraX, lastTime;

/* ---------- localStorage save ---------- */
const SAVE_KEY = 'retro-skok-save-v1';
function saveProgress(){
  const s = { score: state.score, lives: state.lives, best: state.best };
  try { localStorage.setItem(SAVE_KEY, JSON.stringify(s)); showTempMsg('Zapisano'); } catch(e){}
}
function loadProgress(){
  try{
    const raw = localStorage.getItem(SAVE_KEY);
    if(raw){
      const s = JSON.parse(raw);
      if(typeof s.score === 'number') state.score = s.score;
      if(typeof s.lives === 'number') state.lives = s.lives;
      if(typeof s.best === 'number') state.best = s.best;
      showTempMsg('Wczytano zapis');
    }
  }catch(e){}
}
function clearSave(){
  localStorage.removeItem(SAVE_KEY);
  showTempMsg('Zapis wyczyszczony');
}

/* ---------- init / generate ---------- */
function init(){
  state.running = true;
  state.paused = false;
  // keep best
  state.best = state.best || 0;
  // if no save, defaults; otherwise load
  loadProgress();
  platforms = [];
  spikes = [];
  particles = [];
  cameraX = 0;
  // starter platform
  const startY = CANVAS_PIXEL_H * 0.65;
  platforms.push({ x: -180, y: startY, w: 420, h: 12 });
  // player
  player = {
    x: 80,
    y: startY - 32,
    w: 12, h: 16,
    vx: 0, vy: 0,
    onGround: false,
    canDouble: true,
    blink: 0
  };
  // pre-generate
  let px = platforms[0].x + platforms[0].w;
  for(let i=0;i<8;i++) px = generatePlatform(px);
  lastTime = performance.now();
  updateHUD();
}

function rnd(a,b){ return a + Math.random()*(b-a); }
function clamp(v,a,b){ return Math.max(a, Math.min(b, v)); }

function generatePlatform(fromX){
  const gap = rnd(cfg.spawnGapMin, cfg.spawnGapMax);
  const w = rnd(cfg.platformMinW, cfg.platformMaxW);
  const base = CANVAS_PIXEL_H * 0.6;
  const yVar = rnd(-48,48);
  const y = clamp(base + yVar, CANVAS_PIXEL_H*0.32, CANVAS_PIXEL_H*0.82);
  const p = { x: fromX + gap, y: Math.round(y), w: Math.round(w), h: 12 };
  platforms.push(p);
  if(Math.random() < cfg.spikeChance && p.w > 80){
    const sx = Math.round(p.x + rnd(6, p.w - 26));
    spikes.push({ x: sx, y: p.y - 10, w: 18, h: 10 });
  }
  return p.x + p.w;
}

/* ---------- input ---------- */
const keys = {};
window.addEventListener('keydown', e => {
  keys[e.key] = true;
  if(e.key === 'p' || e.key === 'P'){ togglePause(); }
  if(e.key === 'r' || e.key === 'R'){ init(); }
  // ensure audio resume on key
  if(e.key && audioCtx && audioCtx.state === 'suspended') audioCtx.resume();
});
window.addEventListener('keyup', e => { keys[e.key] = false; });

document.getElementById('pauseBtn').addEventListener('click', togglePause);
document.getElementById('restartBtn').addEventListener('click', ()=>init());
document.getElementById('clearBtn').addEventListener('click', ()=>{ clearSave(); state.score=0; state.lives=3; updateHUD(); });

function togglePause(){
  state.paused = !state.paused;
  document.getElementById('pauseBtn').textContent = state.paused ? 'Wznów (P)' : 'Pauza (P)';
  showCenter(state.paused ? 'PAUZA' : null);
}

/* ---------- collisions ---------- */
function aabb(A,B){
  return !(A.x + A.w < B.x || A.x > B.x + B.w || A.y + A.h < B.y || A.y > B.y + B.h);
}

/* ---------- update ---------- */
function update(dt){
  if(state.paused || !state.running) return;

  // controls: left/right
  const left = keys['ArrowLeft'] || keys['a'];
  const right = keys['ArrowRight'] || keys['d'];
  const jumpKey = keys['ArrowUp'] || keys[' '] || keys['w'];

  if(left && !right) player.vx = -cfg.moveSpeed;
  else if(right && !left) player.vx = cfg.moveSpeed;
  else player.vx *= 0.8;

  // jump (allow double)
  if(jumpKey){
    if(!player._jumpHeld && (player.onGround || player.canDouble)){
      player.vy = -cfg.jumpSpeed;
      if(!player.onGround) player.canDouble = false;
      player.onGround = false;
      spawnParticles(player.x + player.w/2, player.y + player.h, 6);
      playBeep({freq: 760, dur:0.12, type:'square', vol:0.16, bend:0.7});
    }
    player._jumpHeld = true;
  } else player._jumpHeld = false;

  // physics
  player.vy += cfg.gravity * dt;
  player.vy = clamp(player.vy, -900, 1000);
  player.x += player.vx * dt;
  player.y += player.vy * dt;

  // camera smoothing
  const targetCam = player.x - cfg.cameraLead;
  cameraX += (targetCam - cameraX) * clamp(dt * 8, 0, 1);

  // landing detection
  player.onGround = false;
  for(let p of platforms){
    if(p.x + p.w < cameraX - 120) continue;
    if(p.x > cameraX + CANVAS_PIXEL_W + 120) continue;
    const prevY = player.y - player.vy * dt;
    if(player.x + player.w > p.x + 1 && player.x < p.x + p.w - 1){
      if(prevY + player.h <= p.y && player.y + player.h >= p.y){
        player.y = p.y - player.h;
        player.vy = 0;
        player.onGround = true;
        player.canDouble = true;
        // landing sound small
        if(!player._landedLast){
          playBeep({freq:220, dur:0.06, type:'triangle', vol:0.06, bend:0});
        }
        player._landedLast = true;
      }
    }
  }
  if(!player.onGround) player._landedLast = false;

  // spikes collision
  for(let s of spikes){
    if(aabb(player, s)){
      if(player.blink <= 0){
        hitSpike();
      }
    }
  }

  // fall off screen
  if(player.y > CANVAS_PIXEL_H + 40){
    loseLife();
  }

  // advance score when platforms are removed (passed)
  while(platforms.length && platforms[0].x + platforms[0].w < cameraX - 200){
    platforms.shift();
    state.score += 5;
    playBeep({freq: 980, dur:0.08, type:'square', vol:0.08, bend:0.2});
    if(state.score > state.best) state.best = state.score;
    saveProgress(); // auto-save on progress
  }
  while(spikes.length && spikes[0].x + spikes[0].w < cameraX - 200) spikes.shift();

  // generate ahead
  while(platforms[platforms.length-1].x < cameraX + CANVAS_PIXEL_W + 200){
    const nextFrom = platforms[platforms.length-1].x + platforms[platforms.length-1].w;
    generatePlatform(nextFrom);
  }

  // particles update
  for(let i=particles.length-1;i>=0;i--){
    const p = particles[i];
    p.life -= dt;
    if(p.life <= 0){ particles.splice(i,1); continue; }
    p.vy += cfg.gravity * 0.6 * dt;
    p.x += p.vx * dt; p.y += p.vy * dt;
  }

  if(player.blink > 0) player.blink = Math.max(0, player.blink - dt);

  updateHUD();
}

function hitSpike(){
  if(player.blink > 0) return;
  state.lives -= 1;
  player.blink = 1.4;
  player.vy = -240; player.vx = -80;
  spawnParticles(player.x + player.w/2, player.y + player.h/2, 18);
  playNoise({dur:0.18, vol:0.22});
  if(state.lives <= 0) gameOver();
  saveProgress();
}

function loseLife(){
  if(player.blink > 0) return;
  state.lives -= 1;
  if(state.lives <= 0) gameOver();
  else {
    // respawn to first platform
    const p = platforms[0];
    player.x = p.x + 24;
    player.y = p.y - player.h;
    player.vx = 0; player.vy = 0;
    player.blink = 1.2;
    spawnParticles(player.x + player.w/2, player.y + player.h/2, 12);
    playBeep({freq:160, dur:0.12, type:'sawtooth', vol:0.12});
    saveProgress();
  }
}

function gameOver(){
  state.running = false;
  showCenter('KONIEC GRY — ' + state.score, true);
  playNoise({dur:0.4, vol:0.25});
  // update best
  if(state.score > state.best) state.best = state.score;
  saveProgress();
}

/* ---------- particles ---------- */
function spawnParticles(x,y,count=6){
  for(let i=0;i<count;i++){
    particles.push({
      x: x + rnd(-6,6),
      y: y + rnd(-6,6),
      vx: rnd(-120,120),
      vy: rnd(-240,-40),
      life: rnd(0.25,0.7),
      size: Math.round(rnd(1,3))
    });
  }
}

/* ---------- drawing ---------- */
function draw(){
  // clear (palette bg)
  ctx.fillStyle = '#0c1418';
  ctx.fillRect(0,0,CANVAS_PIXEL_W, CANVAS_PIXEL_H);

  // simple stars or static
  for(let i=0;i<30;i++){
    ctx.fillStyle = (i%7===0) ? '#3ad' : '#244';
    const sx = (i*37 + Math.floor(cameraX/6)) % CANVAS_PIXEL_W;
    const sy = (i*23) % (CANVAS_PIXEL_H*0.5);
    ctx.fillRect(sx, sy, 1,1);
  }

  // parallax mountains (pixel blocks)
  drawMountains();

  // platforms
  for(const p of platforms) drawPlatform(p);

  // spikes
  for(const s of spikes) drawSpike(s);

  // particles
  for(const p of particles){
    ctx.globalAlpha = clamp(p.life/0.7,0,1);
    ctx.fillStyle = '#d99b4a';
    ctx.fillRect(Math.round(p.x - cameraX), Math.round(p.y), p.size, p.size);
    ctx.globalAlpha = 1;
  }

  // player (pixel blocky)
  drawPlayer();
}

function drawMountains(){
  const baseY = CANVAS_PIXEL_H * 0.55;
  ctx.fillStyle = '#132a2e';
  // repeat triangles
  for(let i=-2;i<8;i++){
    const mx = Math.round((i*120) - (cameraX*0.15 % 160));
    ctx.beginPath();
    ctx.moveTo(mx, baseY);
    ctx.lineTo(mx + 60, baseY - 60);
    ctx.lineTo(mx + 120, baseY);
    ctx.closePath();
    ctx.fill();
    // highlight
    ctx.fillStyle = '#17383b';
    ctx.fillRect(mx + 52, baseY - 60, 6, 40);
    ctx.fillStyle = '#132a2e';
  }
}

function drawPlatform(p){
  const x = Math.round(p.x - cameraX);
  const y = Math.round(p.y);
  const w = p.w;
  // shadow bar below
  ctx.fillStyle = '#071014';
  ctx.fillRect(x+1, y+8, w, 4);
  // tileizer: draw rectangles
  ctx.fillStyle = '#f3d06e';
  ctx.fillRect(x, y, w, p.h);
  // top darker strip
  ctx.fillStyle = '#d2a54a';
  ctx.fillRect(x, y, w, 4);
  // little pixels
  ctx.fillStyle = '#386';
  for(let gx = x+4; gx < x+w-4; gx += 12) ctx.fillRect(gx, y+6, 2, 2);
}

function drawSpike(s){
  const x = Math.round(s.x - cameraX);
  const y = Math.round(s.y);
  // base
  ctx.fillStyle = '#111';
  ctx.fillRect(x, y+6, s.w, s.h-6);
  // triangles pixel
  ctx.fillStyle = '#444';
  const spikesN = Math.max(1, Math.round(s.w / 8));
  for(let i=0;i<spikesN;i++){
    const sx = x + i*(s.w/spikesN);
    ctx.fillRect(Math.round(sx+((s.w/spikesN)/4)), y-6, Math.round((s.w/spikesN)/2), 6);
  }
}

function drawPlayer(){
  const x = Math.round(player.x - cameraX);
  const y = Math.round(player.y);
  if(player.blink > 0){
    if(Math.floor(player.blink * 10) % 2 === 0) return; // blink
  }
  // shadow
  ctx.fillStyle = '#051014';
  ctx.fillRect(x+1, y+player.h+2, player.w+4, 3);
  // body (pixel block)
  ctx.fillStyle = '#66c2ff';
  ctx.fillRect(x, y, player.w, player.h);
  // eyes
  ctx.fillStyle = '#00141a';
  ctx.fillRect(x+2, y+4, 2,2);
  ctx.fillRect(x+7, y+4, 2,2);
}

/* ---------- HUD / UI ---------- */
function updateHUD(){
  const el = document.getElementById('hud');
  el.textContent = `Punkty: ${Math.floor(state.score)}   Życia: ${state.lives}   Najlepszy: ${state.best}`;
}

/* ---------- center message ---------- */
let centerTimer = null;
function showCenter(text, persistent=false){
  const el = document.getElementById('centerMsg');
  if(!text){ el.style.display='none'; el.textContent=''; return; }
  el.style.display='block';
  el.textContent = text;
  if(!persistent){
    clearTimeout(centerTimer);
    centerTimer = setTimeout(()=>{ el.style.display='none'; }, 1200);
  }
}
function showTempMsg(msg){
  showCenter(msg, false);
}

/* ---------- main loop ---------- */
function frame(now){
  const dt = Math.min(0.033, (now - lastTime)/1000);
  lastTime = now;
  update(dt);
  draw();
  requestAnimationFrame(frame);
}

/* ---------- start ---------- */
loadProgress();
init();
requestAnimationFrame(frame);

/* ---------- small niceties: auto-save every 7s ---------- */
setInterval(saveProgress, 7000);

/* ---------- resume audio on first interaction ---------- */
window.addEventListener('pointerdown', ()=>{ if(audioCtx && audioCtx.state === 'suspended') audioCtx.resume(); else ensureAudio(); }, { once:true });

</script>
</body>
</html>

