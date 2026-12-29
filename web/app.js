'use strict';
const $=id=>document.getElementById(id);
const token=location.hash.slice(1)||sessionStorage.arena;
if(token){sessionStorage.arena=token;history.replaceState(null,'','/')}
let cfg={roles:roles.map((_,i)=>({shared:i>0,base:'',model:'',backup:'',key:''})),
  styles:[[0,1,1],[2,1,1]],rounds:3,remember:false};
let match=null,controller=null,active=0,ready=false,scroll=true;
const players=[],editors=[];
function el(tag,text,cls){
  const node=document.createElement(tag);
  node.textContent=text;
  if(cls)node.className=cls;
  return node;
}
function say(text){$('status').textContent=text}
async function api(path,body,signal){
  let response;
  try{
    response=await fetch('/'+path,{method:'POST',headers:{'X-Arena':token,'Content-Type':'application/json'},body:JSON.stringify(body),signal});
  }catch(e){throw Error('本机服务连接中断，请重新启动辩论场。')}
  if(!response.ok)throw Error('会话已失效，请从启动窗口重新打开。');
  const data=await response.json();
  if(data.error)throw Error(data.error);
  return data;
}
let queue=Promise.resolve(),locked=false;
function profile(op,name='@last',config=cfg){
  const request={op,name,config:op==='save'?structuredClone(config):undefined};
  const run=queue.then(()=>api('profiles',request));
  queue=run.catch(()=>{});
  return run;
}
function setNames(names,selected=''){
  $('presets').replaceChildren(new Option('当前配置',''),...names.map(n=>new Option(n,n)));
  $('presets').value=selected;
}
function autosave(){
  if(locked)return;
  $('presets').value='';
  $('saved').textContent='正在保存…';
  return profile('save').then(()=>{$('saved').textContent='已在本机保存设置'}).catch(e=>{$('saved').textContent=e.message});
}
function endpoint(i){return cfg.roles[cfg.roles[i].shared?0:i]}
function build(){
  roles.forEach((role,i)=>{
    const p=$('player').content.firstElementChild.cloneNode(true);
    p.querySelector('strong').textContent=role;
    if(i<2)[voices,rigor,lengths].forEach((items,j)=>{
      const sel=document.createElement('select');
      items.forEach((s,k)=>sel.add(new Option(s,k)));
      sel.setAttribute('aria-label',role+['风格','严谨度','篇幅'][j]);
      sel.onchange=()=>{cfg.styles[i][j]=+sel.value;autosave()};
      p.querySelector('.styles').append(sel);
    });
    players.push(p);$('players').append(p);
    const box=$('editor').content.firstElementChild.cloneNode(true);
    const fields={};
    for(const k of ['shared','base','model','backup','key'])fields[k]=box.querySelector('.'+k);
    box.querySelector('strong').textContent=role;
    if(!i)box.querySelector('label').hidden=true;
    fields.shared.onchange=()=>{box.querySelector('.fields').hidden=fields.shared.checked};
    fields.base.oninput=()=>{fields.key.value=''};
    box.onfocusin=()=>{active=i;editors.forEach((x,j)=>x.box.classList.toggle('active',j===i))};
    editors.push({...fields,box});$('editors').append(box);
  });
}
function sync(){
  $('rounds').value=cfg.rounds;
  players.forEach((p,i)=>{
    p.querySelector('span').textContent=endpoint(i).model||'尚未配置';
    p.querySelectorAll('select').forEach((s,j)=>s.value=cfg.styles[i][j]);
  });
  render();
}
function render(){
  const busy=!!controller,done=match?.done;
  $('options').disabled=!!match||!ready;
  for(const id of ['presets','save','remove'])$(id).disabled=!!match||!ready;
  $('settings').disabled=busy||done||!ready;
  $('reset').disabled=!match;
  $('export').disabled=!match?.entries.length;
  $('play').disabled=!!done||!ready;
  $('play').textContent=busy?'暂停接力':done?'本场结束':match?'继续':'开始辩论';
  $('early').disabled=!match||match.count<2||!!match.verdict||match.judging;
  $('subject').textContent=match?.topic||$('topic').value.trim()||'请填写辩题';
  $('phase').textContent=done?'比赛结束':!match?'准备开赛':!busy?'已暂停':match.verdict?'赛后感言':match.judging?'评委评分':'交锋中';
  const rounds=match?.rounds||cfg.rounds;
  $('round').textContent='已完成 '+Math.floor((match?.count||0)/2)+' / '+rounds+' 轮';
  $('progress').max=rounds*2;$('progress').value=match?.count||0;
  const feed=$('feed');
  if(!match?.entries.length){
    const empty=el('div','', 'empty');
    empty.append(el('b','正方  ×  反方'),el('p','双方每轮各发言一次，评委按百分制打分。'),el('p','逻辑 30  ·  反驳 30  ·  论据 25  ·  表达 15'));
    feed.replaceChildren(empty);
  }else{
    feed.querySelector('.empty')?.remove();
    for(const e of match.entries.slice(feed.children.length)){
      const card=el('article','','side'+e.index);
      card.append(el('strong',e.title),el('small',e.model),el('p',e.text));
      feed.append(card);
    }
    if(scroll)feed.scrollTop=feed.scrollHeight;
  }
}
function settings(){
  editors.forEach((f,i)=>{
    const p=cfg.roles[i];
    f.shared.checked=p.shared;f.shared.onchange();
    for(const k of ['base','model','backup','key'])f[k].value=p[k]||'';
  });
  $('remember').checked=cfg.remember;$('issue').textContent='';
  $('modal').showModal();editors[0].base.focus();
}
function validate(config){
  for(const [i,p] of config.roles.entries()){
    if(p.shared)continue;
    let u;
    try{u=new URL(p.base)}catch{}
    if(!u||/[?#@\\\s]/.test(p.base)||!(u.protocol==='https:'||
      (u.protocol==='http:'&&['127.0.0.1','localhost','[::1]'].includes(u.hostname))))
      throw Error(roles[i]+'的接口地址无效，请使用 HTTPS 或本机 HTTP 地址。');
    if(!p.model||p.model.length>160||p.backup.length>160)throw Error('请检查'+roles[i]+'的模型 ID。');
  }
}
function draft(){
  const next=structuredClone(cfg);
  next.remember=$('remember').checked;
  next.roles=editors.map(f=>({shared:f.shared.checked,base:f.base.value.trim(),model:f.model.value.trim(),
    backup:f.backup.value.trim(),key:f.shared.checked?'':f.key.value.trim()}));
  validate(next);return next;
}
$('settings').onclick=settings;
$('cancel').onclick=()=>$('modal').close();
$('modal').onclose=()=>editors.forEach(f=>f.key.value='');
document.querySelectorAll('[data-url]').forEach(b=>b.onclick=()=>{
  const f=editors[active];
  if(f.shared.checked){f.shared.checked=false;f.shared.onchange()}
  if(f.base.value!==b.dataset.url){f.base.value=b.dataset.url;f.key.value='';f.model.value='';f.backup.value=''}
  f.model.focus();
});
$('check').onclick=()=>{
  try{draft();$('issue').textContent='格式有效，未调用模型。'}catch(e){$('issue').textContent=e.message}
};
$('apply').onclick=async()=>{
  try{
    const next=draft();
    $('apply').disabled=true;
    await profile('save','@last',next);
    locked=false;cfg=next;$('presets').value='';sync();$('modal').close();
    $('saved').textContent='已保存 · '+(cfg.remember?'系统凭据库':'密钥仅本次使用');
    say(match?'已更新模型，可继续本次发言。':'准备就绪，可以开始辩论。');
  }catch(e){$('issue').textContent=e.message}
  finally{$('apply').disabled=false}
};
$('topic').oninput=render;
$('rounds').onchange=()=>{
  cfg.rounds=Math.min(50,Math.max(1,Math.floor(+$('rounds').value)||1));sync();autosave();
};
async function load(name){
  ready=false;render();
  try{
    const data=await profile('load',name);
    locked=!!data.warning;
    $('saved').textContent=data.warning||'';
    if(data.config.roles){
      cfg=data.config;
      cfg.roles.forEach(p=>p.key=p.key||'');
      if(name!=='@last')await autosave();
      say(cfg.remember?'已加载设置。':'已加载设置，使用需要密钥的接口请先填写 API Key。');
    }else say('先配置模型，再开始第一场辩论。');
    setNames(data.names,name==='@last'?'':name);
  }catch(e){locked=true;say(e.message);$('presets').value=''}
  finally{ready=true;sync()}
}
$('presets').onchange=()=>{if($('presets').value)load($('presets').value)};
$('save').onclick=async()=>{
  const n=prompt('预设名称（含模型、轮数及双方风格）',$('presets').value)?.trim();
  if(!n)return;
  if(n==='@last'||n.length>40)return say('名称最多 40 字，不能使用 @last。');
  if([...$('presets').options].some(x=>x.value===n)&&!confirm('覆盖同名预设？'))return;
  try{validate(cfg);setNames((await profile('save',n)).names,n);say('已保存「'+n+'」'+(cfg.remember?'':'，不含密钥。'))}catch(e){say(e.message)}
};
$('remove').onclick=async()=>{
  const n=$('presets').value;
  if(!n)return say('请先选择要删除的预设。');
  if(confirm('删除「'+n+'」及其独立密钥？当前配置仍保留。')){
    try{setNames((await profile('delete',n)).names);say('已删除预设。')}catch(e){say(e.message)}
  }
};
function pause(){
  controller?.abort();controller=null;render();
  say('已暂停。已发出的请求可能计费，继续时会重新请求未完成的发言。');
}
async function run(){
  try{validate(cfg)}catch(e){settings();$('issue').textContent=e.message;return}
  if(!match){
    const topic=$('topic').value.trim();
    if(!topic)return say('请填写辩题。');
    match=new Match(topic,cfg);
  }
  const job=controller=new AbortController();
  const signal=job.signal;
  const delay=ms=>new Promise((resolve,reject)=>{
    const cancel=()=>{clearTimeout(timer);reject(Error('暂停'))};
    const timer=setTimeout(()=>{signal.removeEventListener('abort',cancel);resolve()},ms);
    signal.addEventListener('abort',cancel,{once:true});
  });
  let malformed=0;
  try{
    while(!match.done && !signal.aborted){
      const t=match.task(),p=endpoint(t.index);
      say(t.title+' · '+p.model+' 正在思考…');render();
      const result=await requestTurn(t,p,data=>api('chat',data,signal),delay,say);
      if(signal.aborted)return;
      if(!match.accept(t,result.text,result.model)){
        if(malformed++)throw Error('两次评分格式异常，请更换评委模型或继续重试。');
        say('评分格式异常，将自动重评一次。');
      }
      render();
      if(!match.done)await delay(500);
    }
    if(!signal.aborted)say(match.verdict.winner+' · 两位辩手已回应赛果。');
  }catch(e){if(!signal.aborted)say(e.message)}
  finally{if(controller===job){controller=null;render()}}
}
$('feed').onscroll=()=>{const f=$('feed');scroll=f.scrollHeight-f.scrollTop-f.clientHeight<45};
$('play').onclick=()=>controller?pause():run();
$('early').onclick=()=>{
  if(confirm('仅按已完成的整轮评分，结束辩论并通知双方？')){pause();match.early();run()}
};
$('reset').onclick=()=>{
  if(confirm('清空本场记录并保留配置？')){pause();match=null;scroll=true;render();say('配置已沿用，可修改辩题。')}
};
$('export').onclick=()=>{
  const link=document.createElement('a');
  link.href=URL.createObjectURL(new Blob([match.record()],{type:'text/plain;charset=utf-8'}));
  link.download='辩论记录-'+Date.now()+'.txt';link.click();setTimeout(()=>URL.revokeObjectURL(link.href),1000);
};
$('quit').onclick=async()=>{
  if(!confirm('退出本机服务？未导出的比赛记录将丢失。'))return;
  pause();await queue;await api('quit',{});sessionStorage.removeItem('arena');
  document.body.replaceChildren(el('h1','辩论场已退出，可以关闭此页。'));
};
build();load('@last');
