'use strict';
const fs=require('node:fs'), path=require('node:path'), http=require('node:http'), os=require('node:os');
const {spawn}=require('node:child_process');
const {setTimeout:delay}=require('node:timers/promises');
const {effects}=require('./models');
const board=require('./keyboard');
const network=require('./network');
const profiles=require('./profiles');
const live=require('./live');
const {port}=network;
const loopback='127.0.0.1';
const localURL='http://'+loopback+':'+port;
const files = new Map([
  ['/', ['public/index.html','text/html']], ['/app.js',['public/app.js','text/javascript']],
  ['/studio.js',['public/studio.js','text/javascript']],
  ['/zones.js',['public/zones.js','text/javascript']],
  ['/layers.js',['public/layers.js','text/javascript']], ['/controls.js',['public/controls.js','text/javascript']],
  ['/style.css',['public/style.css','text/css']], ['/icon.png',['../docs/icon.png','image/png']]
]);
let group={}, sharing='', busyUntil=0, listener, updating=false;
let revision=Date.now();
live.notify(()=>revision++);

async function operate(cmd) {
  if (!cmd || typeof cmd.action!=='string') throw Error('Choose a setting.');
  // Live playback already checks the device on each frame. A synchronous
  // HID enumeration here can interrupt the receiver's short polling interval.
  if (cmd.action==='detect') return {detected:live.running()||board.devices().length===1,revision};
  if (cmd.action!=='read' && cmd.revision!==undefined && cmd.revision!==revision)
    throw Error('Another panel changed the keyboard. Refresh to see the latest settings.');
  if (cmd.action!=='read' && Date.now()<busyUntil) throw Error('Saving the lighting. Please wait a second.');
  if (cmd.action==='tryPress')return {played:live.tryPress(cmd.led)};
  if(live.problem())live.resume();
  if(live.problem())throw Error(live.problem());
  const active=live.current();
  if(live.running() && ['read','store','remove','import','schedule'].includes(cmd.action)){
    const model=require('./models').models.find(m=>m.pid===active.pid);
    const library=profiles.metadata(model.pid);
    if(cmd.action!=='read'){profiles.run({model},cmd,library,active);revision++}
    return {state:active,model,...profiles.info(library),revision,timeZone:Intl.DateTimeFormat().resolvedOptions().timeZone};
  }
  const previous=live.running()?active:null;
  live.stop();
  const b=board.open();
  let held=false, before;
  try {
    const library=profiles.metadata(b.model.pid);
    before=previous?.pid===b.model.pid?previous:live.reconcile(board.read(b));
    const result=state=>{
      if(cmd.action!=='read'){
        held=live.show(b,state);
        live.remember(state);
      }
      return {state,model:b.model,...profiles.info(library),
        revision:cmd.action==='read'?revision:++revision,timeZone:Intl.DateTimeFormat().resolvedOptions().timeZone};
    };
    if(cmd.action==='read')return result(before);
    if(cmd.action==='look'){
      const value=live.resting(b.model,before,cmd.look,cmd.keys);
      return result(profiles.run(b,{action:'scene',pid:cmd.pid,value},library,before));
    }
    if(['store','import','load','remove','undo','redo','scene','schedule'].includes(cmd.action))
      return result(profiles.run(b,cmd,library,before));
    if(cmd.action==='save'&&before.look){
      board.validate(cmd,b.model);
      busyUntil=Date.now()+1600;
      try{
        board.restore(b,live.fallback(before));
        board.change(b,cmd);
        await delay(1400);
      }finally{board.restore(b,before);busyUntil=0}
      return result(before);
    }
    board.change(b,cmd);
    if (cmd.action==='save') busyUntil=Date.now()+1400;
    const state=board.read(b);
    if(before.look && ['level','idle'].includes(cmd.action)) {
      state.look=before.look;
      if(cmd.action==='idle')state.level=before.level;
    }
    if (cmd.action==='save') await delay(1400);
    if ((cmd.action==='effect' && state.mode!==cmd.mode) ||
        (cmd.action==='level' && Math.abs(state.level-cmd.value)>4) ||
        (cmd.action==='idle' && state.idle!==cmd.value) ||
        (cmd.action==='paint' && (state.mode!==24 || state.type!==+cmd.breathe ||
          cmd.keys.some((k,i)=>k ? state.regions[i]!==0 || state.colors[i*3]!==k[0] || state.colors[i*3+1]!==k[1] : state.regions[i]!==1)))) {
      throw Error('The keyboard reported a different setting. Refresh and retry.');
    }
    if(cmd.action!=='idle' && cmd.action!=='save')profiles.record(library.h,before,state);
    return result(state);
  } catch(e) {
    if(!held&&before?.look){
      try{board.restore(b,before);held=live.show(b,before)}catch{}
    }
    throw e;
  } finally {if(!held)b.close()}
}
// Run only while the app is open. No system timers, startup tasks or permanent saves.
const triggered=new Set();
async function schedule(now=new Date()) {
  if(!fs.existsSync(network.configDir) || Date.now()<busyUntil)return;
  const time=now.toTimeString().slice(0,5);
  for(const file of fs.readdirSync(network.configDir)) {
    const match=/^profiles-(\d+)\.json$/.exec(file);
    if(!match)continue;
    const pid=Number(match[1]);
    for(const profile of profiles.metadata(pid).profiles) {
      const key=now.toDateString()+'-'+profile.id+'-'+time;
      if(profile.time!==time || triggered.has(key))continue;
      const devices=board.devices();
      if(devices.length!==1)continue;
      await operate({action:'load',pid,id:profile.id});
      if(triggered.size>500)triggered.clear();
      triggered.add(key);
    }
  }
}
async function decode(req) {
  let body='';
  req.setEncoding('utf8');
  for await(const str of req) {
    body+=str;
    if(body.length>12000) throw Error('Request too large.');
  }
  return JSON.parse(body);
}
function handler(ip) {
  const remote=ip!==loopback, authority=ip+':'+port;
  return async (req,res)=>{
    res.setHeader('Cache-Control','no-store');
    res.setHeader('X-Content-Type-Options','nosniff');
    res.setHeader('Referrer-Policy','no-referrer');
    res.setHeader('Content-Security-Policy',"default-src 'self'; style-src 'self' 'unsafe-inline'; frame-ancestors 'none'; object-src 'none'; base-uri 'none'; form-action 'none'");
    function json(status,data) {
      res.writeHead(status,{'Content-Type':'application/json'});
      res.end(JSON.stringify(data));
    }
    const deny=()=>json(403,{error:'Use the paired KeyGlow RGB app.'});
    try {
      if (req.headers.host!==authority) return deny();
      if (remote) {
        const address=req.socket.remoteAddress;
        const peer=group.peers?.find(p=>p.ip===address);
        if (group.self?.ip!==ip || !await network.verify(address,peer)) return deny();
      }
      if(req.method==='GET' && files.has(req.url)) {
        const [f,type]=files.get(req.url);
        const data=fs.readFileSync(path.join(__dirname,f));
        res.writeHead(200,{'Content-Type':type+'; charset=utf-8'});
        return res.end(data);
      }
      if (req.method==='GET' && req.url==='/hosts') {
        const peers = remote ? [] : (group.peers||[]).map(({id,name,online,os})=>({id,name,online,os}));
        return json(200,{here:group.self?.name||os.hostname(),remote,peers,effects,port,sharing:remote?'':sharing});
      }
      if(req.method!=='POST' || req.headers.origin!=='http://'+authority ||
        req.headers['x-keyglow']!=='1' || req.headers['content-type']!=='application/json') return deny();
      if (!remote && req.url==='/settings') {
        const options=await decode(req);
        const {action,ids}=options;
        if(action==='battery')return json(200,{level:await require('./battery').battery()});
        if(['inspect','rates','delay','sleep'].includes(action)) {
          if(Date.now()<busyUntil)throw Error('Wait for the keyboard to finish saving.');
          const b=board.open();
          try {
            const values=board.tuning(b,options);
            if(live.current())live.current().sleep=values.sleep;
            if(action!=='inspect')revision++;
            return json(200,{values,revision});
          } finally {b.close()}
        }
        if(action==='quit') {
          if(Date.now()<busyUntil) throw Error('Wait for the keyboard to finish saving.');
          live.quit();
          res.once('finish',()=>process.exit(0));
          return json(200,{closed:true});
        }
        if (action==='pair' && Array.isArray(ids)) {
          await network.choose(ids);
          await refresh();
          return json(200,{saved:true});
        }
        if (action==='list') return json(200,await network.options());
        return deny();
      }
      if (req.url!=='/control') return deny();
      const {target,cmd}=await decode(req);
      if(target==='here') return json(200,await operate(cmd));
      if (remote) return deny(); // A remote client cannot use this machine to reach another one.
      const peer=group.peers?.find(p=>p.id===target);
      if (!peer) return deny();
      return json(200,await network.relay(peer,cmd,group.self));
    } catch(e) { json(400,{error:e.message || 'Cannot open the keyboard.'}) }
  };
}
async function refresh() {
  if (updating) return;
  updating=true;
  try {
    try { group=await network.load();sharing=''; }
    catch { group={};sharing='Sharing paused. Check Tailscale.' }
    if (listener && listener.ip!==group.self?.ip) {
      listener.server.close(); listener=undefined;
    }
    if (!listener && group.self) {
      const ip=group.self.ip;
      const server=http.createServer({requestTimeout:10000},handler(ip));
      listener={ip,server};
      server.on('error',()=>{sharing='Cannot start Tailscale sharing.';listener=undefined});
      server.listen(port,ip);
    }
  } finally {updating=false}
}
function launch() {
  let exe,args;
  if(process.platform==='win32') {
    exe=[process.env['ProgramFiles(x86)']+'/Microsoft/Edge/Application/msedge.exe',
      process.env.ProgramFiles+'/Google/Chrome/Application/chrome.exe'].find(p=>fs.existsSync(p));
    args=['--app='+localURL,'--window-size=810,940'];
    if(!exe) {exe='rundll32.exe';args=['url.dll,FileProtocolHandler',localURL]}
  } else if(process.platform==='darwin') {
    exe='/usr/bin/open';
    args=fs.existsSync('/Applications/Google Chrome.app')?
      ['-na','Google Chrome','--args','--app='+localURL,'--window-size=900,855'] : [localURL];
  } else {
    exe=['/usr/bin/chromium','/usr/bin/google-chrome-stable','/usr/bin/google-chrome'].find(p=>fs.existsSync(p));
    args=['--app='+localURL,'--window-size=900,855'];
    if (!exe) {exe='xdg-open';args=[localURL]}
  }
  spawn(exe,args,{detached:true,stdio:'ignore'}).unref();
}
async function main(args) {
  if(args[0]==='pair') {
    await network.pair(args.slice(1));
    console.log('Sharing updated. Allow up to 15 seconds for open panels to refresh.');
    return;
  }
  if(args[0]==='status') {
    const {state,model}=await operate({action:'read'});
    console.log(model.name,model.variant,state.transport,state.level,state.mode,state.idle);
    return;
  }
  const ui=args[0]!=='--serve';
  const server=http.createServer({requestTimeout:10000},handler(loopback));
  server.on('error',e=>{
    if (e.code==='EADDRINUSE' && ui) launch();
    else {console.error(e.message);process.exitCode=1}
  });
  server.listen(port,loopback,async()=>{
    live.resume();
    for(const signal of ['SIGTERM','SIGINT'])process.once(signal,()=>{try{live.quit()}finally{process.exit(0)}});
    await refresh();
    setInterval(refresh,15000).unref();
    setInterval(()=>{if(Date.now()>=busyUntil)try{live.retry()}catch{}},15000).unref();
    setInterval(()=>schedule().catch(()=>{}),20000).unref();
    console.log('KeyGlow RGB',localURL);
    if (ui) launch();
  });
}
if (require.main===module) main(process.argv.slice(2)).catch(e=>{console.error(e.message);process.exitCode=1});
module.exports={handler,operate,schedule};
