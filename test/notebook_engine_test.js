// Run with Node: node test/notebook_engine_test.js (no Flutter build).
const fs=require('node:fs'),assert=require('node:assert/strict');
const source=fs.readFileSync('assets/notebook/engine.js','utf8');
const e=new Function(source+';return createNotebookEngine(s=>String(s).trim());')();
const r=name=>({name,mother:'م',year:'2010',section:'أ'});
assert.equal(e.priorIssue([0,1,2],2,i=>i===0),1);
assert.equal(e.priorIssue([0,1,2],2,()=>true),-1);
assert.ok(e.appendIssue([r('باسم')],'أحمد'));
assert.equal(e.appendIssue([r('أحمد')],'باسم'),'');
assert.ok(e.appendIssue([r('باسم'),r('أحمد')],'حسن'));
assert.ok(e.appendConfirmed([r('أحمد')],[r('أحمد'),r('باسم')],r('باسم')));
assert.equal(e.appendConfirmed([r('باسم')],[r('أحمد'),r('باسم')],r('أحمد')),false);
assert.equal(e.index([r('أحمد'),r('أحمد')]).get('أحمد').length,2);
assert.equal(e.priorIssue([0,1,2,3],3,i=>i===0||i===2),1);
assert.ok(e.appendIssue([r('أحمد'),r('خالد')],'باسم'));
assert.equal(e.appendConfirmed([r('أحمد')],[r('أحمد'),{...r('باسم'),year:'2011'}],r('باسم')),false);
new Function(source+'\n'+fs.readFileSync('assets/notebook/app.js','utf8'));
console.log('Notebook engine safety tests passed');
