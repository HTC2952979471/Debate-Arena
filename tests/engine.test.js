const test=require('node:test'), assert=require('node:assert/strict');
const {Match,score,requestTurn}=require('../web/engine.js');
const good='正方：26,28,21,13\n反方：28,24,20,14\n正方回应切题，反方论据略有不足。';
const start=()=>new Match('测试',{rounds:50,styles:[[1,2,2],[2,0,0]]});
test('score limits and tiebreaks',()=>{
  assert.equal(score(good).winner,'正方胜');
  assert.equal(score(good.replace('28,24','28,26')).winner,'反方胜（同分，论证逻辑占优）');
  assert.equal(score(good.replace('26,','31,')),null);
  assert.equal(score(good.replace('28,24,20,14','26,28,21,13')).winner,'平局');
});
test('50 rounds + judge and both reactions',()=>{
  const m=start();
  for(let i=0;i<100;i++){
    const t=m.task();
    assert.equal(t.index,i%2);
    assert.match(t.instruction,i%2?/漏洞/:/证据局限/);
    m.accept(t,'发言'+i,'m');
  }
  assert.equal(m.task().index,2);
  assert.equal(m.accept(m.task(),'bad','j'),false);
  m.accept(m.task(),good,'j');
  for(const i of [0,1]){
    const t=m.task();
    assert.match(t.record,/正方胜/);assert.equal(t.index,i);
    m.accept(t,'收到','m');
  }
  assert.ok(m.done);assert.equal(m.entries.length,103);
});
test('early only scores complete pairs',()=>{
  const m=start();
  for(const text of ['a','b','ignore-me'])m.accept(m.task(),text,'m');
  m.early();assert.ok(m.judging);assert.doesNotMatch(m.task().record,/ignore-me/);
});
test('503, fallback, retry-after, quota and cancellation',async()=>{
  const ids=[],waits=[],endpoint={model:'main',backup:'backup'};
  const run=(post,delay=ms=>waits.push(ms))=>requestTurn({},endpoint,post,delay,()=>{});
  const data=await run(({model})=>{
    ids.push(model);return model==='main'?{status:503}:{text:'ok'};
  });
  assert.equal(data.model,'backup');
  assert.deepEqual(ids,['main','main','main','main','backup']);
  assert.deepEqual(waits.map(ms=>Math.floor(ms/1000)),[2,4,8,16]);
  await assert.rejects(run(()=>({status:503,retry:'200'})),/两分钟/);
  await assert.rejects(run(()=>({status:401})),/401/);
  await assert.rejects(run(()=>({status:429})),/429/);
  await assert.rejects(run(()=>({status:503}),()=>{throw Error('暂停')}),/暂停/);
});
