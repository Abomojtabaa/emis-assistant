(()=>{'use strict';
if(location.origin!=='https://edustd.ur.gov.iq'||!/^\/studentssch\/?$/.test(location.pathname))return;
const previous=document.getElementById('emis-bridge-host');
if(previous){window.emisNotebookShowTools?.();return;}
const S={sex:'SexId',branch:'AccId',year:'Birth',nation:'NationalityId',eligible:'CancelReasonId',religion:'ReligionId',lang:'StdLangId',vision:'BlindId',fail:'FailerId',section:'SectionId'};
const str=v=>String(v??'').trim(), digits=s=>str(s).replace(/[٠-٩]/g,c=>String(c.charCodeAt(0)-1632)).replace(/[۰-۹]/g,c=>String(c.charCodeAt(0)-1776));
const norm=s=>digits(s).normalize('NFKC').replace(/[\u0640\u064b-\u065f\u0670\u200e\u200f]/g,'').replace(/[أإآٱ]/g,'ا').replace(/ى/g,'ي').replace(/\s+/g,' ').trim();
const stage=s=>norm(s);
const section=s=>norm(s).replace(/^شعب[ةه]\s*/,'').replace(/^\s*[(:-]\s*|\s*[)]\s*$/g,'').replace(/ه‍/g,'ه').trim();
const isAffiliated=r=>affiliated.has(key(r));
const notebookSection=r=>isAffiliated(r)?'ض':r[8];
const cmp=new Intl.Collator('ar',{sensitivity:'base',numeric:true});
const engine=createNotebookEngine(norm);
const full=r=>r.slice(0,4).join(' '), mother=r=>r.slice(4,6).join(' '), key=r=>[norm(full(r)),norm(mother(r)),r[6],stage(r[7])].join('|');
const partsOf=r=>r.slice(0,4).map(str);
function compareStudent(a,b){const x=partsOf(a),y=partsOf(b);return engine.validParts(x)&&engine.validParts(y)?engine.compareParts(x,y):engine.compare(full(a),full(b));}
const delay=ms=>new Promise(r=>setTimeout(r,ms));
let confirming=false,cancelled=false,busy=false,students=[],selected=new Set(),finished=new Set(),uncertain=new Set(),affiliated=new Set(),blocked=new Set(),batch=null,entering=false;
const config=Object.create(null), scopeCache=new Map(), audit=new Map(), groupLists=new Map();
const updateNotes=new Map(), manualReview=new Map(), officialAffiliated=new Set();
let lastCompletedIds=[], orphanUncertain=[];
let nativeMode=false, pendingPrompt=null, promptSequence=0;
function requestNative(kind,message,options=[],suggestion=''){
  if(pendingPrompt)return Promise.reject(Error('هناك تأكيد قيد الانتظار'));
  return new Promise(resolve=>{pendingPrompt={id:++promptSequence,kind,message,options,suggestion,resolve};});
}
function answerNative(id,value){
  const p=pendingPrompt;if(!p||p.id!==id)return 'stale';
  if(value!==null&&(p.kind==='confirm'?value!==true:!p.options.includes(value)))return 'invalid';
  pendingPrompt=null;p.resolve(value);return 'ok';
}
let mixedSchool=false, schoolLabel='', setupNeeded=true, operation='idle', history=[];
let restoreDecision=false, terminateRequested=false, terminated=false;
let stageLabel='', loadedOptionsKey='', loadedOptions=Object.create(null), settingsMessage='';
let stageKey='', acknowledged='', inFlight='', restoreBlocked=false, missingIds=[], startedAt=0, activeScope='', lastPage=null, outside=[], checked=false, auditedAt='';
const sid=r=>str(r[13]);
const validId=id=>/^\d{1,24}$/.test(id);
const resolved=i=>['existing','saved','updated'].includes(audit.get(i));
const readyToWrite=i=>['new','update'].includes(audit.get(i));
const deferReview=i=>['difference','conflict'].includes(audit.get(i))&&!uncertain.has(key(students[i]));
const strictText=engine.exactText;
const strictName=(a,b)=>strictText(a)===strictText(b);
const ruleSnapshot=()=>engine.genderRule(config,mixedSchool);
function checkpoint(){return JSON.stringify({v:1,scope:stageKey,config:ruleSnapshot(),plan:batch?[...batch.ids.map(i=>sid(students[i])),...missingIds]:[],aff:students.filter(isAffiliated).map(sid),confirmed:students.filter(r=>finished.has(key(r))).map(sid),uncertain:[...new Set([...students.filter(r=>uncertain.has(key(r))).map(sid),...orphanUncertain])],inFlight});}
window.emisNotebookCheckpoint=()=>stageKey?checkpoint():'';
window.emisNotebookCheckpointAck=value=>{if(typeof value==='string')acknowledged=value;};
window.emisNotebookActive=()=>busy||confirming||!!pendingPrompt;
window.emisNotebookCanSwitch=()=>!batch&&!busy&&!confirming&&!pendingPrompt&&!terminated&&!terminateRequested&&(!stageKey||acknowledged===checkpoint())?'ok':'unsaved';
window.emisNotebookRelease=()=>{
  if(!terminated||busy||confirming||pendingPrompt||acknowledged!==checkpoint())return 'unsaved';
  students=[];selected.clear();finished.clear();uncertain.clear();affiliated.clear();blocked.clear();status.clear();updateNotes.clear();manualReview.clear();officialAffiliated.clear();scopeCache.clear();invalidateAudit();
  stageKey='';stageLabel='';inFlight='';orphanUncertain=[];history=[];terminated=false;terminateRequested=false;restoreDecision=false;render();$('panel').hidden=true;return 'ok';
};
function finalizeTermination(){
  if(!terminateRequested||busy||confirming||pendingPrompt)return;
  const journal=engine.endCheckpoint(JSON.parse(checkpoint()));
  const keep=new Set(journal.aff),unknown=new Set(journal.uncertain);
  affiliated.clear();uncertain.clear();
  for(const r of students){if(keep.has(sid(r)))affiliated.add(key(r));if(unknown.has(sid(r)))uncertain.add(key(r));}
  const ids=new Set(students.map(sid));orphanUncertain=journal.uncertain.filter(id=>!ids.has(id));
  inFlight='';batch=null;missingIds=[];restoreBlocked=false;restoreDecision=false;selected.clear();lastCompletedIds=[];
  for(const k of Object.keys(config))delete config[k];clearOptionScope();scopeCache.clear();invalidateAudit();status.clear();blocked.clear();
  terminateRequested=false;terminated=true;entering=false;operation='idle';$('studentName').textContent='';tick(0,1);log('أُنهيت الدفعة محلياً. السجلات المحفوظة باقية في الموقع.');refreshOptions();render();
}
function requestTermination(){
  if(terminated)return;
  terminateRequested=true;cancelled=true;
  if(pendingPrompt)answerNative(pendingPrompt.id,null);
  if(busy){log('طُلب الإيقاف النهائي؛ يتوقف الإرسال الجديد وتُحسم نتيجة أي حفظ جارٍ أولاً.');return;}
  finalizeTermination();
}
async function persistBeforeSave(){const value=checkpoint();await waitFor(()=>acknowledged===value,12000);}
function invalidateAudit(){checked=false;auditedAt='';audit.clear();groupLists.clear();activeScope='';lastPage=null;outside=[];}
function guardSession(){if(location.origin!=='https://edustd.ur.gov.iq'||!/^\/studentssch\/?$/.test(location.pathname)||!document.querySelector('a[href*="/logout" i],form[action*="/logout" i],button[formaction*="/logout" i]'))throw Error('انتهت الجلسة أو تغيرت الصفحة؛ أعد الدخول والفحص');}
function validate(r,allowMissingSection=false){if(r.length<9||r.slice(0,6).some(v=>!str(v)))return 'اسم ناقص';if(!/^\d{4}$/.test(r[6]))return 'سنة تولد غير صالحة';if(!stage(r[7]))return 'اسم الصف غير متاح';if(mixedSchool&&!engine.genderFamily(r[9]))return 'جنس الطالب غير مؤكد في المدرسة المختلطة';if(!allowMissingSection&&!section(notebookSection(r)))return 'شعبة مفقودة';return '';}
const host=document.createElement('div');host.id='emis-bridge-host';host.style.cssText='position:fixed;z-index:2147483647;top:8px;left:8px;right:8px;direction:rtl;';document.documentElement.append(host);const root=host.attachShadow({mode:'open'});
root.innerHTML=`<style>:host{font-family:Cairo,sans-serif;color:var(--nb-ink,#0f172a)}*{box-sizing:border-box}button,input,select{font:inherit}button{border:0;border-radius:8px;padding:10px 14px;background:#7e22ce;color:white;cursor:pointer;font-weight:bold}button:disabled{opacity:.45;cursor:not-allowed}button.secondary{background:#e8eff1;color:#173b4b}button.stop{background:#a63e35}#panel{background:var(--nb-card,white);border:1px solid var(--nb-line,#ddd);border-radius:22px;box-shadow:0 10px 40px #0003;width:min(760px,calc(100vw - 16px));margin:auto;max-height:80vh;overflow:auto;padding:16px;font-size:14px}#panel[hidden]{display:none}header{display:flex;justify-content:space-between;align-items:center;gap:8px}h2{margin:0;font-size:19px}p{line-height:1.6;margin:10px 0}.bar{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin:10px 0}.log{white-space:pre-wrap;overflow-wrap:anywhere;background:var(--nb-field,#f8fafc);border-radius:8px;padding:10px;max-height:125px;overflow:auto;line-height:1.6}.table{max-height:270px;overflow:auto;border:1px solid #dbe5e7;border-radius:7px}table{border-collapse:collapse;width:100%;font-size:13px}td,th{padding:7px;border-bottom:1px solid #e5ecee;text-align:right}th{background:#e7f0f1;position:sticky;top:0}input[type=search]{padding:8px;border:1px solid #bacbd0;border-radius:7px}input[type=number]{padding:8px;width:110px}#launch{box-shadow:0 3px 12px #0003}progress{width:100%;height:12px}small{color:#526a72}.warn{color:#9c322b;font-weight:bold}th,td,dialog,input{background:var(--nb-card,white);color:var(--nb-ink,#0f172a)}th,button.secondary{color:var(--nb-accent,#7e22ce);background:var(--nb-soft,#f3e8ff)}dialog{border:none;border-radius:20px;font-family:Cairo,sans-serif}button{border-radius:14px}.warn,small{color:var(--nb-muted,#475569)}[hidden]{display:none!important}#progressPanel{margin:auto;width:min(760px,calc(100vw - 16px));padding:12px;background:var(--nb-card,white);border:1px solid var(--nb-line,#ddd);border-radius:16px;box-shadow:0 4px 20px #0003}#current{font-weight:800;overflow-wrap:anywhere}#options{display:grid;grid-template-columns:repeat(auto-fit,minmax(145px,1fr));gap:8px}.field{padding:6px;border:1px solid var(--nb-line,#ddd);border-radius:8px}.field select{width:100%;padding:6px;background:var(--nb-card,white);color:var(--nb-ink,#0f172a)}.field label{display:block;margin-top:5px}.table{max-height:230px;overflow:auto}td,th{min-width:65px}td:nth-child(2){min-width:145px}</style><section id="progressPanel" hidden><div id="studentName"></div><div id="current">جارٍ التحضير…</div><progress id="progress" value="0" max="1"></progress><div id="count" aria-live="polite">0 / 0</div><div id="metrics"></div><div class="bar"><button id="stop" class="stop" disabled>إيقاف مؤقت</button><button id="resume" hidden>استئناف الإضافة</button><button id="review" class="secondary">عرض الأدوات</button></div></section><section id="panel" hidden><header><h2>جسر الدفتر الإلكتروني | تسجيل الطلاب</h2><button id="hide" class="secondary">طي</button></header><p>راجع المدرسة والأسماء قبل الإضافة.</p><h3>القوائم الإجبارية</h3><p>التثبيت يطبق القيمة المختارة على الدفعة. عند عدم التثبيت تُستخدم بيانات الطالب المتطابقة، أو يُطلب اختيار صريح قبل الحفظ.</p><div id="options"></div><div class="bar"><button id="loadOptions" class="secondary">تحميل خيارات النموذج من الموقع</button></div><div class="bar"><input id="search" type="search" placeholder="البحث بالاسم أو الشعبة"></div><div id="stats" class="log" aria-live="polite"></div><div id="sectionStats" class="log"></div><div class="bar"><button id="audit" class="secondary">تدقيق البيانات والمطابقة</button><button id="resetPrefs" class="secondary">مسح الإعدادات المثبتة</button></div><p id="info">اختر الصف من الشريط العلوي.</p><div class="bar"><button id="all" class="secondary">تحديد الكل</button><button id="none" class="secondary">إلغاء التحديد</button><button id="affAll" class="secondary">الكل انتساب</button><button id="affNone" class="secondary">الكل غير منتسب</button><button id="scan" class="secondary" disabled>فحص المسجلين سابقاً</button><button id="run" disabled>إضافة الطلاب المختارين</button><button id="resetBatch" class="secondary" hidden>إنهاء الدفعة الحالية</button></div><div class="table"><table><thead><tr><th>اختيار</th><th>اسم الطالب</th><th>التولد</th><th>شعبة EMIS</th><th>انتساب</th><th>شعبة الدفتر</th><th>الحالة</th></tr></thead><tbody id="rows"></tbody></table></div><p class="warn">الانتساب اختياري. المنتسب: الشعبة النهائية «ض». غير المنتسب: شعبة EMIS الأصلية أو الشعبة المثبتة. افتراضياً جميع الطلاب غير منتسبين؛ حدد الانتساب قبل البدء. عند غياب الشعبة يمكن تسجيل الطالب منتسباً فقط؛ اختر الانتساب ثم تحديد الكل.</p><div id="log" class="log" role="status">جاهز.</div></section>`;
const $=id=>root.getElementById(id), log=t=>{$('log').textContent=t; $('current').textContent=t;if(history[history.length-1]?.message!==t){history.push({at:new Date().toISOString(),message:String(t)});if(history.length>60)history.shift();}}, tick=(n,m)=>{$('progress').max=Math.max(1,m);$('progress').value=n;$('count').textContent=n+' / '+m;updateMetrics();};
window.emisNotebookShowTools=()=>{if(entering&&busy)return 'busy';$('panel').hidden=nativeMode;return 'open';};
window.emisNotebookToggleTools=()=>{if(entering&&busy)return 'busy';$('panel').hidden=!$('panel').hidden;return $('panel').hidden?'closed':'open';};
window.emisNotebookPanelState=()=> entering||$('panel').hidden?'collapsed':'open';
function collapseCurtain(){const panel=$('panel');if(panel.hidden)return;try{const motion=panel.animate([{transform:'translateY(0)',opacity:1},{transform:'translateY(-105%)',opacity:0}],{duration:220,easing:'ease-in',fill:'none'});motion.onfinish=()=>{panel.hidden=true;};motion.oncancel=()=>{panel.hidden=true;};}catch(_){panel.hidden=true;}}
$('hide').onclick=()=>{collapseCurtain();};
$('review').onclick=()=>{if(!busy){$('progressPanel').hidden=true;window.emisNotebookShowTools();}};
$('stop').onclick=()=>{cancelled=true;log('طُلب الإيقاف. إن أُرسل الحفظ ننتظر التحقق منه، وإلا نتوقف قبل الحفظ.');$('stop').disabled=true;};
$('resume').onclick=()=>run();
window.emisNotebookBusy=()=>busy || confirming || !!batch || !!pendingPrompt;
function running(v){busy=v;$('stop').disabled=!v;$('resume').hidden=v||!batch;$('review').disabled=v;$('loadOptions').disabled=v||!!batch;for(const e of $('options').querySelectorAll('input,select'))e.disabled=v||!!batch;for(const id of ['all','none','search','affAll','affNone','scan','resetBatch'])if($(id))$(id).disabled=v;if($('run'))$('run').disabled=v||!selected.size;if(v){$('progressPanel').hidden=nativeMode;}if(!v){render();finalizeTermination();}}
function abort(){guardSession();if(!navigator.onLine)throw Error('انقطع الاتصال؛ أعد الفحص قبل الاستئناف');if(cancelled){let e=Error('تم الإيقاف بطلب المستخدم');e.paused=true;throw e;}}
function ask(message){
  if(nativeMode)return requestNative('confirm',message).then(v=>v===true);
  return new Promise(resolve=>{
    const dialog=document.createElement('dialog');
    dialog.dir='rtl';
    dialog.style.maxWidth='85vw';
    const p=document.createElement('p');
    p.textContent=message;
    dialog.append(p);
    for(const [label,result] of [['إلغاء','cancel'],['متابعة','yes']]){
      const button=document.createElement('button');
      button.textContent=label;
      button.onclick=()=>dialog.close(result);
      dialog.append(button);
    }
    dialog.onclose=()=>{dialog.remove();resolve(dialog.returnValue==='yes');};
    root.append(dialog);
    dialog.showModal();
  });
}
let status=new Map();
const canAff=i=>{let r=students[i],k=key(r);return !validate(r,true)&&!finished.has(k)&&!uncertain.has(k)&&!blocked.has(k)&&!officialAffiliated.has(k);};
const eligible=i=>canAff(i)&&!validate(students[i],isAffiliated(students[i]));
function setRowAff(i,v){let r=students[i],k=key(r);if(v)affiliated.add(k);else affiliated.delete(k);checked=false;auditedAt='';audit.delete(i);if(!finished.has(k)&&!blocked.has(k)&&!uncertain.has(k))status.delete(i);}
function render(){
  const q=norm($('search').value),body=$('rows'),locked=busy||!!batch;body.replaceChildren();
  for(let i=0;i<students.length;i++){
    let r=students[i],k=key(r),problem=validate(r,isAffiliated(r)),st=status.get(i)||problem||'جاهز';
    if(q&&!norm(full(r)+' '+r[8]+' '+notebookSection(r)).includes(q))continue;
    let tr=document.createElement('tr');
    const cell=val=>{let c=document.createElement('td');c.textContent=val;tr.append(c);};
    const check=(value,disabled,label,change)=>{let td=document.createElement('td'),box=document.createElement('input');box.type='checkbox';box.checked=value;box.disabled=disabled;box.setAttribute('aria-label',label);box.onchange=()=>{change(box.checked);render();};td.append(box);tr.append(td);};
    check(selected.has(i),locked||resolved(i),'اختيار '+full(r),v=>v?selected.add(i):selected.delete(i));
    for(const val of [full(r),r[6],r[8]])cell(val);
    check(isAffiliated(r),locked||!canAff(i),'انتساب '+full(r),v=>setRowAff(i,v));
    cell(notebookSection(r));cell(st);body.append(tr);
  }
  for(const id of ['all','none','affAll','affNone'])$(id).disabled=locked;
  $('scan').disabled=busy||confirming||!students.length;$('audit').disabled=busy||confirming||!students.length;$('resetPrefs').disabled=locked;
  $('resetBatch').hidden=!batch;$('resetBatch').disabled=busy;$('loadOptions').disabled=busy||confirming||!stageKey;for(const e of $('options').querySelectorAll('input,select'))e.disabled=locked;
  $('run').disabled=busy||(!batch&&!selected.size);$('run').textContent=batch?'استئناف الإضافة والتحديث':'إضافة وتحديث الطلاب المختارين';
  updateStats();$('info').textContent=students.length?`الصف: ${students[0][7]} | العدد: ${students.length} | المحدد: ${selected.size} | المنتسبون المحددون: ${[...selected].filter(i=>isAffiliated(students[i])).length} | المسجلون: ${students.filter(r=>finished.has(key(r))).length} | للمراجعة: ${students.filter(r=>blocked.has(key(r))||uncertain.has(key(r))).length}`:'اختر الصف من الشريط العلوي.';
}
$('search').oninput=render;
$('audit').onclick=()=>scanOnly();
$('resetPrefs').onclick=async()=>{if(busy||batch||!await ask('مسح القيم المثبتة لهذا الصف؟'))return;for(const k of Object.keys(config))delete config[k];clearOptionScope();settingsMessage='';scopeCache.clear();invalidateAudit();refreshOptions();render();};
$('all').onclick=()=>{if(busy||batch)return;students.forEach((r,i)=>{if(!resolved(i))selected.add(i);});render();};
$('none').onclick=()=>{if(busy||batch)return;selected.clear();render();};
function bulkAffiliation(v){if(busy||batch)return;const ids=students.map((r,i)=>i).filter(canAff);for(const i of ids)setRowAff(i,v);render();}
$('affAll').onclick=()=>bulkAffiliation(true);$('affNone').onclick=()=>bulkAffiliation(false);
$('resetBatch').onclick=async()=>{if(busy||!batch)return;if(await ask('إنهاء الدفعة الحالية ومسح إعداداتها؟ السجلات المحفوظة تبقى في الموقع.'))requestTermination();};
const visible=e=>!!e&&e.isConnected&&e.getClientRects().length>0;
const controls=(selector)=>Array.from(document.querySelectorAll(selector)).filter(visible);
function unique(a,label){if(a.length!==1)throw Error('لم يمكن تحديد '+label+' بشكل فريد ('+a.length+')');return a[0];}
function selectFor(k){let name='studentNew.'+S[k];let hits=controls('select').filter(e=>e.getAttribute('name')===name);if(hits.length===1)return hits[0];let labels={sex:'الجنس',branch:'الفرع',year:'سنة التولد',nation:'الجنسية',eligible:'سبب لا يحق له',religion:'الديانة',lang:'لديه لغة',vision:'البصر',fail:'لديه رسوب',section:'الشعبة'};let wanted=norm(labels[k]);hits=controls('label').filter(e=>norm(e.textContent)===wanted).flatMap(e=>e.control?.tagName==='SELECT'?[e.control]:e.nextElementSibling?.tagName==='SELECT'?[e.nextElementSibling]:Array.from(e.parentElement.querySelectorAll('select')));return unique([...new Set(hits)].filter(visible),labels[k]);}
function textFor(i){let placeholders=['أدخل الاسم الأول','اسم الأب','اسم الجد','اسم أب الجد','اسم الأم','اسم أب الأم'];return unique(controls('input').filter(e=>norm(e.placeholder)===norm(placeholders[i])),placeholders[i]);}
function buttonFor(text){return unique(controls('button').filter(e=>norm(e.textContent)===norm(text)),text);}
function checkbox(){return unique(controls('input[type=checkbox]#isAffiliated'),'الانتساب');}
async function waitFor(fn,ms=15000){let until=Date.now()+ms,last;while(Date.now()<until){try{let x=fn();if(x)return x;}catch(e){if(e.paused)throw e;last=e;}await delay(160);}throw Error(last?.message||'انتهت مهلة انتظار استجابة الموقع');}
function enabled(e){return visible(e)&&!e.disabled&&!e.readOnly;}
function setNative(el,value){let proto=el.tagName==='SELECT'?HTMLSelectElement.prototype:HTMLInputElement.prototype;Object.getOwnPropertyDescriptor(proto,'value').set.call(el,value);el.dispatchEvent(new Event('input',{bubbles:true}));el.dispatchEvent(new Event('change',{bubbles:true}));}
function optFor(el,label,isSection=false){let n=isSection?section(label):norm(label);let opts=Array.from(el.options).filter(o=>!o.disabled&&(isSection?section(o.textContent):norm(o.textContent))===n);return unique(opts,'خيار '+label);}
async function choose(k,label){abort();let el=await waitFor(()=>{let e=selectFor(k);return enabled(e)&&e;});let o=optFor(el,label,k==='section');if(el.value!==o.value){setNative(el,o.value);}let stable=0;await waitFor(()=>{abort();let e=selectFor(k);if(!enabled(e)||e.value!==optFor(e,label,k==='section').value){stable=0;return false;}if(!stable)stable=Date.now();return Date.now()-stable>=480;},7000);}
async function fill(i,val){abort();let el=await waitFor(()=>{let e=textFor(i);return enabled(e)&&e;});if(el.value!==val){setNative(el,val);}let stable=0;await waitFor(()=>{abort();if(textFor(i).value!==val){stable=0;return false;}if(!stable)stable=Date.now();return Date.now()-stable>=240;},7000);}
const labels={sex:'الجنس',branch:'الفرع',year:'سنة التولد',nation:'الجنسية',eligible:'أهلية الاشتراك',religion:'الديانة',lang:'اللغة',vision:'البصر',fail:'الرسوب',section:'الشعبة'};
const fields=engine.presetFields;
const scopeFields=['sex','branch'];
function clearOptionScope(){loadedOptionsKey='';loadedOptions=Object.create(null);setupNeeded=true;}
function settingsReady(){return !!stageKey&&!!config.sex?.label&&!!config.branch?.label&&loadedOptionsKey===engine.optionScope(stageKey,config.sex.label,config.branch.label);}
function settingsValid(){return settingsReady()&&!!findLabel(settingOptions('sex'),config.sex.label,'sex')&&!!engine.exactBranch(config.branch.label,settingOptions('branch'))&&fields.every(k=>!config[k]?.fixed||!!findLabel(settingOptions(k),config[k].label,k));}
function settingOptions(k){if(k==='sex'){const expected=engine.rosterGender(students,schoolLabel);return liveOptions(k).filter(v=>!expected||engine.genderFamily(v)===expected);}if(k==='branch')return liveOptions(k);return settingsReady()?(loadedOptions[k]||[]):[];}
function checkScope(r,sex,branch){if(!stageKey||!norm(stageLabel)||norm(r[7])!==norm(stageLabel))throw Error('بيانات الطالب لا تنتمي إلى الصف المستورد؛ لم يتم الحفظ.');if(!norm(branch)||norm(config.branch?.label)!==norm(branch))throw Error('الفرع الفعلي لا يطابق الفرع الذي اختاره المستخدم؛ لم يتم الحفظ.');const expected=engine.genderFamily(r[9]),actual=engine.genderFamily(sex);if((mixedSchool&&!expected)||!actual||(expected&&actual!==expected))throw Error('الجنس المختار لا يطابق بيانات الطالب في EMIS؛ لم يتم الحفظ.');}
function checkFixedFields(){for(const k of fields){const rule=config[k];if(rule?.fixed&&!(k==='sex'&&mixedSchool)&&(!rule.label||!findLabel(liveOptions(k),rule.label,k)))throw Error('القيمة المثبتة غير متاحة لحقل '+labels[k]+' — افتح إعدادات الصف وصححها قبل الاستئناف.');}}
function liveOptions(k){
  try{
    const e=selectFor(k);
    return [...new Set(Array.from(e.options).filter(o=>!o.disabled&&str(o.value)&&str(o.textContent)&&!/^اختر|^حدد/.test(norm(o.textContent))).map(o=>str(o.textContent)))];
  }catch(_){return [];}
}
function refreshOptions(){
  for(const k of fields){
    const options=settingOptions(k), row=$('option_'+k), saved=config[k]||{label:'',fixed:false};
    row.replaceChildren();
    const title=document.createElement('strong');title.textContent=labels[k];row.append(title);
    const select=document.createElement('select');select.setAttribute('aria-label',labels[k]);
    const empty=document.createElement('option');empty.value='';empty.textContent=options.length?'اختر قيمة':'تُحمّل من نموذج الموقع';select.append(empty);
    for(const name of options){const o=document.createElement('option');o.value=name;o.textContent=name;select.append(o);}
    // Retain an already selected label when a dependent list is temporarily absent.
    if(saved.label&&!options.includes(saved.label)){const o=document.createElement('option');o.value=saved.label;o.textContent=saved.label+' (تحتاج تحققاً)';select.append(o);}
    select.value=saved.label;select.disabled=busy||!!batch;
    const changed=()=>{applyRule(k,select.value,!!select.value);};
    select.onchange=changed;row.append(select);
  }
}
for(const k of fields){const row=document.createElement('div');row.className='field';row.id='option_'+k;$('options').append(row);}
function findLabel(options,value,k){
  if(!str(value))return '';
  const equal=k==='section'?section:norm;
  const matches=options.filter(x=>equal(x)===equal(value));
  return matches.length===1?matches[0]:'';
}
function sourceValue(r,k){
  if(k==='year')return r[6];
  if(k==='section')return r[8];
  if(k==='sex')return r[9];
  if(k==='nation')return r[10];
  if(k==='religion')return r[11];
  if(k==='lang')return r[12];
  return '';
}
function pickValue(r,k,options,suggestion){
  if(nativeMode)return requestNative('choice',full(r)+' — اختر '+labels[k]+' لهذا الطالب',options,suggestion).then(v=>{if(v!==null)return v;cancelled=true;const e=Error('أُلغي اختيار '+labels[k]);e.paused=true;throw e;});
  return new Promise((resolve,reject)=>{
    const dialog=document.createElement('dialog');dialog.dir='rtl';dialog.style.maxWidth='85vw';
    const p=document.createElement('p');p.textContent=full(r)+' — اختر '+labels[k]+' لهذا الطالب';dialog.append(p);
    const select=document.createElement('select');select.style.width='100%';
    const blank=document.createElement('option');blank.value='';blank.textContent='اختر قيمة';select.append(blank);
    for(const name of options){const o=document.createElement('option');o.value=name;o.textContent=name;select.append(o);}
    select.value=suggestion||'';
    const ok=document.createElement('button');ok.textContent='اعتماد';ok.onclick=()=>{if(select.value)dialog.close('yes');};
    const cancel=document.createElement('button');cancel.textContent='إيقاف';cancel.onclick=()=>dialog.close('cancel');
    dialog.append(select,ok,cancel);dialog.onclose=()=>{const value=select.value;dialog.remove();if(dialog.returnValue==='yes'&&value)resolve(value);else{cancelled=true;let e=Error('أُلغي اختيار '+labels[k]);e.paused=true;reject(e);}};
    root.append(dialog);dialog.showModal();
  });
}
async function resolveField(r,k){
  abort();const options=liveOptions(k), rule=fields.includes(k)?config[k]||{}:{};
  if(!options.length)throw Error('لا توجد خيارات حية لحقل '+labels[k]);
  if(k==='year'||k==='section'){
    const source=k==='year'?r[6]:notebookSection(r);
    const value=findLabel(options,source,k);
    if(!value)throw Error('القيمة الخاصة بالطالب غير متاحة لحقل '+labels[k]+' ('+str(source)+') — '+full(r)+'؛ راجع بيانات EMIS وخيارات الموقع. لم يتم الحفظ.');
    return value;
  }
  if(k==='branch'){
    const target=engine.exactBranch(config.branch?.label,options);
    if(!target)throw Error('الفرع الذي اخترته غير متاح في الموقع؛ راجع إعدادات الصف.');
    return target;
  }
  if(k==='sex'){
    const family=engine.genderFamily(r[9]);
    if(family){
      const matches=options.filter(x=>engine.genderFamily(x)===family);
      if(matches.length===1)return matches[0];
      if(matches.length>1)return await pickValue(r,k,matches,findLabel(matches,rule.label,k));
      throw Error('جنس الطالب غير متاح في نموذج الدفتر');
    }
    if(mixedSchool)throw Error('جنس الطالب غير مؤكد في المدرسة المختلطة');
    if(!rule.fixed)return await pickValue(r,k,options,findLabel(options,rule.label,k));
  }
  if(rule.fixed){
    const value=findLabel(options,rule.label,k);
    if(!value)throw Error('القيمة المثبتة غير متاحة لحقل '+labels[k]);
    if(k==='sex'){const known=engine.rosterGender(students,schoolLabel);if(known&&engine.genderFamily(value)!==known)throw Error('الجنس المثبت غير مطابق للصف');}
    return value;
  }
  const source=sourceValue(r,k);
  let value=findLabel(options,source,k);
  if(value)return value;
  return await pickValue(r,k,options,findLabel(options,rule.label,k));
}
async function resolveScope(r){
  const id=key(r);if(scopeCache.has(id)){const cached=scopeCache.get(id);checkScope(r,cached.sex,cached.branch);return cached;}
  const sex=await resolveField(r,'sex');await choose('sex',sex);
  const branch=await resolveField(r,'branch');checkScope(r,sex,branch);await choose('branch',branch);
  const scope={sex,branch};scopeCache.set(id,scope);return scope;
}
function verifyForm(r,ex){checkScope(r,ex.sex,ex.branch);for(const [k,label] of Object.entries(ex)){let el=selectFor(k),selectedOpt=el.selectedOptions[0];if(!selectedOpt||(k==='section'?section(selectedOpt.textContent)!==section(label):norm(selectedOpt.textContent)!==norm(label)))throw Error('قيمة غير مطابقة قبل الحفظ: '+labels[k]);}for(let i=0;i<6;i++)if(textFor(i).value!==r[i])throw Error('أحد حقول الاسم لم يثبت بعد التعبئة');if(checkbox().checked!==isAffiliated(r))throw Error('حالة الانتساب غير مطابقة');}
function applyRule(k,label,fixed){
  if(!fields.includes(k)||typeof label!=='string'||typeof fixed!=='boolean')return 'invalid';
  if(batch&&(k==='branch'||k==='sex'&&!mixedSchool))return 'busy';
  if(k==='sex'&&mixedSchool)fixed=false;
  if(!scopeFields.includes(k)&&!settingsReady())return 'unavailable';
  if(label&&!settingOptions(k).includes(label))return 'invalid';
  const changed=config[k]?.label!==label;
  config[k]={label,fixed:!!label&&!(k==='sex'&&mixedSchool)};setupNeeded=true;
  if(scopeFields.includes(k)&&changed){clearOptionScope();settingsMessage='اضغط معلومات الطلبة بعد تحديد الجنس والفرع.';}
  scopeCache.clear();invalidateAudit();refreshOptions();render();return 'ok';
}
async function loadPresetOptions(){
  if(busy||confirming||!stageKey)return false;
  const sex=config.sex?.label,branch=config.branch?.label;
  clearOptionScope();
  if(sex&&!findLabel(settingOptions('sex'),sex,'sex')){settingsMessage='الجنس المحفوظ لا يطابق بيانات الصف أو خيارات الموقع.';return false;}
  if(!sex||!branch){settingsMessage='اختر الجنس والفرع أولاً.';return false;}
  if(!engine.exactBranch(branch,liveOptions('branch'))){settingsMessage='الفرع الذي اخترته غير متاح في خيارات الموقع.';return false;}
  try{
    cancelled=false;operation='setup';settingsMessage='جارٍ جلب معلومات الطلبة…';running(true);
    await choose('sex',sex);await choose('branch',branch);await openForm();abort();
    if(!findLabel([selectFor('sex').selectedOptions[0]?.textContent],sex,'sex')||!findLabel([selectFor('branch').selectedOptions[0]?.textContent],branch,'branch'))throw Error('لم يثبت الجنس والفرع');
    const values=Object.create(null);
    for(const k of fields.filter(k=>!scopeFields.includes(k))){values[k]=liveOptions(k);if(!values[k].length)throw Error('لم تظهر خيارات '+labels[k]);}
    config.branch={label:branch,fixed:true};loadedOptions=values;loadedOptionsKey=engine.optionScope(stageKey,sex,branch);
    settingsMessage='تم تحميل القيم الخاصة بالصف والجنس والفرع المحددة.';return true;
  }catch(e){clearOptionScope();settingsMessage='تعذر تحميل معلومات الطلبة: '+e.message;return false;}
  finally{operation='idle';running(false);$('progressPanel').hidden=true;refreshOptions();}
}
$('loadOptions').onclick=()=>loadPresetOptions();
async function initialWorkflow(){
  if(busy||confirming||!stageKey||restoreDecision||terminated||terminateRequested)return;
  setupNeeded=true;
  if(await loadPresetOptions()&&settingsValid()){setupNeeded=false;await scanOnly(true);}
}
async function finishSettings(){
  if(restoreDecision||terminated||terminateRequested)return;
  if(!settingsValid()){settingsMessage='حمّل معلومات الطلبة وصحح القيم المثبتة غير المتاحة أولاً.';setupNeeded=true;return;}
  setupNeeded=false;await scanOnly(true);
}
function listTable(withElements=false){let tables=controls('table').filter(t=>{let h=Array.from(t.querySelectorAll('thead th')).map(x=>norm(x.textContent));return h.includes(norm('اسم الطالب'))&&h.includes(norm('اسم الأم'))&&h.includes(norm('الشعبة'));});let editable=tables.filter(t=>{let h=Array.from(t.querySelectorAll('thead th')).map(x=>norm(x.textContent));return h.includes('تعديل')&&h.includes('حذف');});let t=unique(editable.length?editable:tables,'جدول الطلاب');let h=Array.from(t.querySelectorAll('thead th')).map(x=>norm(x.textContent));let idx=x=>h.indexOf(norm(x));let a=idx('اسم الطالب'),b=idx('اسم الأم'),c=idx('التولد'),d=idx('الشعبة'),exam=h.filter(x=>x===norm('الرقم الامتحاني')).length===1?idx('الرقم الامتحاني'):-1;if([a,b,c,d].some(i=>i<0))throw Error('عناوين جدول الدفتر غير مطابقة');const entries=Array.from(t.querySelectorAll('tbody tr')).map(tr=>({tr,td:Array.from(tr.querySelectorAll('td'))})).filter(({td})=>td.length>Math.max(a,b,c,d)).map(({tr,td})=>({tr,record:{name:td[a].textContent,mother:td[b].textContent,year:digits(td[c].textContent),section:td[d].textContent,exam:exam>=0&&td[exam]?digits(td[exam].textContent):''}}));return withElements?entries:entries.map(e=>e.record);}
function matches(r,rows=listTable(),year=r[6]){return rows.filter(x=>norm(x.name)===norm(full(r))&&norm(x.mother)===norm(mother(r))&&x.year===digits(year));}
function sameName(r,rows){return rows.filter(x=>norm(x.name)===norm(full(r)));}
function totalCount(){
  let search=controls('input').find(e=>norm(e.placeholder).includes(norm('ابحث عن الطالب')));
  if(search&&str(search.value))throw Error('امسح البحث الموجود في صفحة الدفتر قبل الفحص أو التسجيل');
  let candidates=controls('h5,h4,h6,span,strong,div,p').map(e=>digits(e.textContent).match(/^\s*عدد\s+الطلبة\s*:\s*(\d+)\s*$/)).filter(Boolean).map(m=>Number(m[1]));
  let totals=[...new Set(candidates)];if(totals.length!==1)throw Error('تعذر قراءة العدد الكلي للطلاب من الموقع');return totals[0];
}
function pager(){
  let btn=(label)=>controls('button').filter(e=>norm(e.textContent).replace(/[<>‹›«»←→❮❯]/g,'').trim()===label);
  let prev=btn('السابق'),next=btn('التالي'),go=btn('انتقل');
  if(!prev.length&&!next.length&&!go.length)return null;
  let p=unique(prev,'زر السابق'),n=unique(next,'زر التالي');
  let box=p.parentElement;while(box&&!box.contains(n))box=box.parentElement;
  if(!box)throw Error('تعذر تحديد شريط صفحات الطلاب');
  let input=unique(Array.from(box.querySelectorAll('input')).filter(visible),'رقم الصفحة');
  let current=Number(digits(input.value));if(!Number.isInteger(current)||current<1)throw Error('رقم صفحة غير صالح');
  return {prev:p,next:n,current};
}
function disabledPage(el){return el.disabled||el.getAttribute('aria-disabled')==='true'||el.classList.contains('disabled');}
const rowsSignature=rows=>JSON.stringify(rows);
async function stablePage(check,allowStop=true,ms=15000){
  let previous=null,stableAt=0;
  return await waitFor(()=>{if(allowStop)abort();else guardSession();let pg=pager(),rows=listTable(),total=totalCount();if(!check(pg,rows,total)){previous=null;return false;}let sig=JSON.stringify([pg?.current??1,total,rows]);if(sig!==previous){previous=sig;stableAt=Date.now();return false;}return Date.now()-stableAt>=650?{pg,rows,total}:false;},ms);
}
async function movePage(state,dir,allowStop){
  if(allowStop)abort();let pg=pager();if(!pg||pg.current!==state.pg.current)throw Error('تغيرت الصفحة أثناء الفحص');let btn=pg[dir];if(disabledPage(btn))throw Error('زر التنقل غير متاح');
  let wanted=pg.current+(dir==='next'?1:-1),before=rowsSignature(state.rows);btn.click();
  return await stablePage((p,rows,total)=>p?.current===wanted&&total===state.total&&rowsSignature(rows)!==before,allowStop);
}
async function collectList(allowStop=true,report=true){
  let state=await stablePage((p,rows,total)=>rows.length<=total&&(total===0||rows.length>0),allowStop);
  let total=state.total;
  for(let i=0;state.pg&&state.pg.current>1;i++){if(i>=500)throw Error('تجاوز حد صفحات الدفتر');state=await movePage(state,'prev',allowStop);}
  let all=[],seen=new Set();
  for(let page=1;page<=500;page++){
    if(allowStop)abort();if(state.total!==total||totalCount()!==total)throw Error('تغير العدد الكلي أثناء الفحص');
    if(state.pg&&state.pg.current!==page)throw Error('تسلسل الصفحات غير مطابق');
    let sig=rowsSignature(state.rows);if(seen.has(sig))throw Error('تكررت صفحة كاملة أثناء الفحص');seen.add(sig);all.push(...state.rows);
    if(report)log(`فحص سجلات الدفتر: صفحة ${page} — ${all.length} من ${total}`);
    if(all.length>total)throw Error('عدد السجلات تجاوز العدد الكلي');
    if(!state.pg||disabledPage(state.pg.next)){if(all.length!==total)throw Error(`قائمة الدفتر غير مكتملة: ${all.length} من ${total}`);lastPage={page:state.pg?.current??1,signature:rowsSignature(state.rows),total};return all;}
    if(all.length===total)throw Error('توجد صفحة إضافية رغم اكتمال العدد؛ أعد الفحص');
    state=await movePage(state,'next',allowStop);
  }throw Error('تجاوز حد صفحات الدفتر');
}
async function openForm(allowStop=true){
  const guard=allowStop?abort:guardSession;
  guard();
  // In edit mode the site may keep the edit button even when information is refreshed.
  // The roster is the read boundary; never use the edit/save action to exit it.
  const info=await waitFor(()=>{guard();const b=buttonFor('معلومات الطلبة');return enabled(b)&&b;});
  info.click();
  await delay(1100);
  await stablePage((pg,rows,total)=>rows.length<=total&&(total===0||rows.length>0),allowStop,20000).catch(e=>{if(e.paused)throw e;throw Error('تحميل قائمة معلومات الطلبة: '+e.message);});
}
async function ensureInsertMode(){
  if(editMode())await openForm();
  await waitFor(()=>{abort();return !editMode()&&enabled(buttonFor('حفظ البيانات'));},10000).catch(e=>{if(e.paused)throw e;throw Error('الموقع لا يزال في نموذج التعديل؛ أعد فتح صفحة الدفتر قبل إضافة طالب جديد. '+e.message);});
}
async function openList(r,allowCache=false){
  let search=controls('input').find(e=>norm(e.placeholder).includes(norm('ابحث عن الطالب')));
  if(search&&str(search.value))throw Error('امسح البحث الموجود في صفحة الدفتر قبل الفحص أو التسجيل');
  const ex=await resolveScope(r),scope=JSON.stringify([ex.sex,ex.branch]);
  if(allowCache&&scope===activeScope&&groupLists.has(scope)&&lastPage){
    try{
      const state=await stablePage((pg,rows,total)=>total===lastPage.total&&(pg?.current??1)===lastPage.page&&rowsSignature(rows)===lastPage.signature,true,2200);
      if(findLabel([selectFor('sex').selectedOptions[0]?.textContent],ex.sex,'sex')&&findLabel([selectFor('branch').selectedOptions[0]?.textContent],ex.branch,'branch')&&state){const fresh=await collectList(true,false);groupLists.set(scope,fresh);return fresh;}
    }catch(e){if(e.paused)throw e;}
  }
  await choose('sex',ex.sex);await choose('branch',ex.branch);abort();
  await openForm();const rows=await collectList(true);if(!findLabel([selectionLabel('sex')],ex.sex,'sex')||!findLabel([selectionLabel('branch')],ex.branch,'branch'))throw Error('تغير الجنس أو الفرع أثناء تحميل القائمة');activeScope=scope;groupLists.set(scope,rows);return rows;
}
// The roster is used only to discover candidates; four separate live
// name fields must be checked before any edit is submitted.
function changeNote(label,oldValue,newValue){
  return label+': من «'+(str(oldValue)||'فارغ')+'» إلى «'+(str(newValue)||'فارغ')+'»';
}
function rowChanges(r,old){
  const out=[];
  if(!strictName(old.mother,mother(r)))out.push(changeNote('اسم الأم وأب الأم',old.mother,mother(r)));
  if(digits(old.year)!==digits(r[6]))out.push(changeNote('التولد',old.year,r[6]));
  if(section(old.section)!==section(notebookSection(r)))out.push(changeNote('الشعبة',old.section,notebookSection(r)));
  return out;
}
function classify(i,rows,byName=engine.index(rows)){
  const r=students[i],k=key(r),same=byName.get(norm(full(r)))||[];
  const sourceNames=students.map(full);
  let type='new',message='غير مسجل — جاهز للإضافة';
  if(engine.uniqueName(full(r),same,sourceNames)){
    const old=same[0];
    if(section(old.section)==='ض'){affiliated.add(k);officialAffiliated.add(k);}
    else officialAffiliated.delete(k);
    const changes=rowChanges(r,old);
    if(!changes.length&&!manualReview.has(k)){
      type=updateNotes.has(k)?'updated':status.get(i)?.startsWith('حُفظ')?'saved':'existing';
      message=type==='updated'?updateNotes.get(k):type==='saved'?status.get(i):isAffiliated(r)?'موجود مسبقاً — مطابق — انتساب (ض)؛ شعبة EMIS: '+(r[8]||'غير محددة'):'موجود مسبقاً — بيانات المطابقة متوافقة';
    }else if(uncertain.has(k)){type='uncertain';message='حفظ أو تعديل غير مؤكد — يلزم التحقق يدوياً';}
    else if(manualReview.has(k)){type='difference';message=manualReview.get(k);}
    else if(validate(r)){type='incomplete';message=validate(r);}
    else{type='update';message='مسجل سابقاً — يحتاج تحديث: '+changes.join('؛ ')+(officialAffiliated.has(k)?'؛ انتساب (ض) محفوظ':'');}
  }else if(same.length||sourceNames.filter(n=>norm(n)===norm(full(r))).length!==1){
    type=same.length>1||sourceNames.filter(n=>norm(n)===norm(full(r))).length!==1?'conflict':'difference';
    message=type==='conflict'?'الاسم الرباعي غير فريد — مراجعة يدوية؛ لن يتم التعديل أو التكرار':'الاسم الرباعي غير مطابق حرفياً — مراجعة يدوية؛ لن يتم التعديل';
  }else if(uncertain.has(k)){type='uncertain';message='حفظ غير مؤكد — يلزم التحقق يدوياً';}
  else if(finished.has(k)||manualReview.has(k)){type='conflict';message='سجل سبق العثور عليه غير ظاهر الآن — مراجعة يدوية';}
  else if(validate(r)){type='incomplete';message=validate(r);}
  if(['existing','saved','updated'].includes(type)){
    finished.add(k);blocked.delete(k);uncertain.delete(k);if(inFlight===sid(r))inFlight='';selected.delete(i);
  }else if(type==='new'||type==='update'){blocked.delete(k);}
  else{blocked.add(k);}
  status.set(i,message);audit.set(i,type);return type;
}
function updateStats(){
  const counts={existing:0,saved:0,updated:0,new:0,update:0,difference:0,conflict:0,uncertain:0,incomplete:0};
  for(const type of audit.values())if(type in counts)counts[type]++;
  const ok=counts.existing+counts.saved+counts.updated,total=students.length;
  $('stats').textContent=total?('EMIS: '+total+' | مطابق: '+ok+' | جاهز للإضافة: '+counts.new+' | يحتاج تحديث: '+counts.update+' | تم تحديثه: '+counts.updated+' | اختلاف: '+counts.difference+' | تشابه: '+counts.conflict+' | ناقص: '+counts.incomplete+' | غير مؤكد: '+counts.uncertain+' | خارج قائمة EMIS المقارنة: '+outside.length+' | الإنجاز: '+Math.round(ok*100/total)+'%'+(checked?'':' — يلزم فحص حديث')):'لم يُجلب صف بعد';
  const sections=new Map();students.forEach((r,i)=>{const label=notebookSection(r)||'بلا شعبة';const row=sections.get(label)||[0,0];row[0]++;if(resolved(i))row[1]++;sections.set(label,row);});
  $('sectionStats').textContent=[...sections.entries()].sort((a,b)=>cmp.compare(a[0],b[0])).map(([name,[n,ok]])=>'شعبة '+name+': '+ok+'/'+n+' ('+Math.round(ok*100/n)+'%)').join('\n');
  updateMetrics();
}
function updateMetrics(){
  if(!$('metrics'))return;
  const elapsed=startedAt?Math.floor((Date.now()-startedAt)/1000):0;
  const ids=batch?.ids||lastCompletedIds,done=ids.filter(resolved).length,review=ids.filter(i=>!resolved(i)&&deferReview(i)).length;
  const saved=ids.filter(i=>audit.get(i)==='saved').length,updated=ids.filter(i=>audit.get(i)==='updated').length,existing=done-saved-updated;
  const fmt=n=>String(Math.floor(n/60)).padStart(2,'0')+':'+String(n%60).padStart(2,'0');
  $('metrics').textContent='حُفظ: '+saved+' | حُدّث: '+updated+' | موجود: '+existing+' | للمراجعة: '+review+' | متبقٍ: '+(ids.length-done-review)+' | الوقت: '+fmt(elapsed)+(saved&&ids.length>done?' | تقدير المتبقي: '+fmt(Math.round(elapsed/saved*(ids.length-done))):'');
}
function requireSafeBatch(){
  if(orphanUncertain.length)throw Error('يوجد حفظ غير مؤكد لطالب لم يعد في قائمة الصف؛ راجع إدارة الدفتر قبل أي إدخال');
  if(restoreBlocked)throw Error('تغيرت قائمة الدفعة المستعادة؛ راجع الصف وأنهِ الدفعة قبل بدء دفعة جديدة');
}
async function preflight(forSave=false){
  abort();
  // Roll back a partial read; never discard a previously completed audit on timeout.
  const maps=[audit,status,scopeCache], sets=[selected,finished,uncertain,blocked,affiliated,officialAffiliated];
  const previousMaps=maps.map(m=>new Map(m)), previousSets=sets.map(v=>new Set(v));
  const previousOutside=outside, previousFlight=inFlight;
  try{
  invalidateAudit();log('مطابقة طلاب الصف مع الدفتر؛ لن يتم الحفظ أثناء الفحص.');
  const groups=new Map();
  for(let i=0;i<students.length;i++){
    const r=students[i];const problem=validate(r,true);
    if(problem){status.set(i,problem);audit.set(i,'incomplete');continue;}
    abort();const scope=await resolveScope(r),id=JSON.stringify([scope.sex,scope.branch]);
    if(!groups.has(id))groups.set(id,[]);groups.get(id).push(i);
  }
  for(const [group,ids] of groups){
    const rows=await openList(students[ids[0]]);abort();if(forSave)checkFixedFields();
    const names=new Set(ids.map(i=>norm(full(students[i]))));
    outside.push(...rows.filter(row=>!names.has(norm(row.name))).map(row=>({...row,scope:group})));
    const byName=engine.index(rows);
    for(const i of ids)classify(i,rows,byName);
    // The official site sorts the saved roster. Local collation differences
    // remain visible in the read-only audit but do not block registration.
    if(!entering)render();
  }
  checked=true;auditedAt=new Date().toISOString();updateStats();
  log('اكتمل الفحص. التحديث للطلاب ذوي الاسم الرباعي الفريد فقط؛ يتحقق المحرك من الحقول الأربعة داخل نموذج التعديل قبل الحفظ. حالات التشابه والمراجعة لا تُرسل.');
  }catch(e){
    maps.forEach((m,i)=>{m.clear();for(const [k,v] of previousMaps[i])m.set(k,v);});
    sets.forEach((v,i)=>{v.clear();for(const k of previousSets[i])v.add(k);});
    outside=previousOutside;inFlight=previousFlight;checked=false;auditedAt='';groupLists.clear();activeScope='';lastPage=null;
    throw e;
  }
}
async function scanOnly(autoSelect=false){if(busy||confirming||pendingPrompt||!students.length)return;cancelled=false;operation='match';running(true);render();try{await preflight();if(autoSelect===true&&!batch&&!selected.size)students.forEach((r,i)=>{if(readyToWrite(i))selected.add(i);});}catch(e){checked=false;log('توقف الفحص: '+e.message);}finally{operation='idle';running(false);$('progressPanel').hidden=true;refreshOptions();render();}}
$('scan').onclick=scanOnly;
async function setAffiliation(wanted){abort();let cb=checkbox();if(cb.checked!==wanted){if(!enabled(cb))throw Error('زر الانتساب غير متاح');cb.click();await delay(1000);}await waitFor(()=>checkbox().checked===wanted,7000);}
async function prepare(r){
  let rows=await openList(r,true);abort();const ex={...await resolveScope(r)};checkFixedFields();
  if(sameName(r,rows).length)return {ready:false,rows,ex};
  await ensureInsertMode();
  // Refresh may change the list; verify again before any insertion.
  rows=await collectList(true,false);
  if(sameName(r,rows).length)return {ready:false,rows,ex};
  for(let i=0;i<6;i++)await fill(i,r[i]);
  for(const k of ['year','nation','eligible','religion','lang','vision','fail']){ex[k]=await resolveField(r,k);if(k==='year'&&!/^\d{4}$/.test(digits(ex[k])))throw Error('سنة التولد المختارة غير صالحة');await choose(k,ex[k]);}
  abort();const wanted=isAffiliated(r);await setAffiliation(false);
  if(wanted){
    const original=findLabel(liveOptions('section'),r[8],'section');
    if(original)await choose('section',original);
    await setAffiliation(true);ex.section='ض';
  }else{ex.section=await resolveField(r,'section');await choose('section',ex.section);}
  await waitFor(()=>{let e=selectFor('section');return checkbox().checked===wanted&&section(e.selectedOptions[0]?.textContent)===section(ex.section);},10000).catch(()=>{throw Error('لم تثبت الشعبة أو حالة الانتساب المطلوبة؛ لم يتم الحفظ.');});
  verifyForm(r,ex);return {ready:true,rows,ex};
}
// HAR verified: the warning button opens the selected row in the same
// form and replaces «حفظ البيانات» with «تعديل البيانات». Never use delete.
const editLabel='تعديل البيانات';
function editMode(){
  return controls('button').some(b=>norm(b.textContent)===norm(editLabel));
}
function selectionLabel(k){return str(selectFor(k).selectedOptions[0]?.textContent);}
function updateFormIdentity(r){
  return engine.exactParts(Array.from({length:4},(_,i)=>textFor(i).value),partsOf(r));
}
function preservedFormValues(){
  const fieldsToChange=[textFor(4),textFor(5),selectFor('year'),selectFor('section'),checkbox()];
  const form=textFor(0).closest('form');
  if(!form||!form.contains(buttonFor(editLabel))||fieldsToChange.some(el=>!form.contains(el)))throw Error('تعذر تحديد نموذج تعديل الطالب بشكل مؤكد');
  return JSON.stringify(Array.from(form.querySelectorAll('input,select,textarea')).filter(el=>!fieldsToChange.includes(el)&&!['submit','button','reset'].includes(el.type)).map(el=>[el.tagName,el.name,el.id,el.type,el.value,el.type==='checkbox'||el.type==='radio'?el.checked:null]));
}
function verifyUpdateForm(r,p){
  if(!editMode()||!updateFormIdentity(r))throw Error('الاسم الرباعي في نموذج التعديل غير مطابق؛ لم يتم الحفظ');
  if(!strictName(textFor(4).value,r[4])||!strictName(textFor(5).value,r[5])||digits(selectionLabel('year'))!==digits(r[6])||section(selectionLabel('section'))!==section(p.target)||checkbox().checked!==p.wanted)throw Error('بيانات التعديل لا تطابق EMIS؛ لم يتم الحفظ');
  if(preservedFormValues()!==p.preserved)throw Error('تغير حقل آخر في النموذج؛ لم يتم الحفظ');
  if(totalCount()!==p.rows.length)throw Error('تغير عدد السجلات قبل التعديل');
}
async function deferEdit(i,message){
  const k=key(students[i]);
  manualReview.set(k,message);blocked.add(k);status.set(i,message);audit.set(i,'difference');selected.delete(i);
  // Do not wait for the unrelated insertion button or convert a technical failure to review.
  // The next read explicitly refreshes the roster.
  groupLists.clear();activeScope='';lastPage=null;
  return null;
}
async function prepareUpdate(i){
  const r=students[i],k=key(r);
  const rows=await openList(r,true);abort();
  const kind=classify(i,rows);
  if(resolved(i))return null;
  if(kind!=='update'){
    if(deferReview(i))return null;
    return await deferEdit(i,'تغير سجل الطالب منذ الفحص — مراجعة يدوية؛ لم يتم التعديل');
  }
  const hits=sameName(r,rows);
  if(!engine.uniqueName(full(r),hits,students.map(full)))return await deferEdit(i,'الاسم الرباعي غير فريد — مراجعة يدوية');
  const old=hits[0],signature=rowsSignature([old]);
  let state=await stablePage((pg,visibleRows,total)=>total===rows.length);
  let entry;
  for(let n=0;n<500;n++){
    abort();
    const entries=listTable(true).filter(e=>norm(e.record.name)===norm(full(r)));
    if(entries.length){
      if(entries.length!==1||rowsSignature([entries[0].record])!==signature)return await deferEdit(i,'تغير سجل الطالب عند فتحه — مراجعة يدوية');
      entry=entries[0];break;
    }
    if(!state.pg||state.pg.current<=1)break;
    state=await movePage(state,'prev',true);
  }
  if(!entry)throw Error('تعذر العثور على السجل في صفحات القائمة؛ أعد الفحص دون تغيير حالة الطالب');
  const edit=unique(Array.from(entry.tr.querySelectorAll('button.btn-warning:not(.btn-danger)')).filter(visible),'زر تعديل الطالب');
  if(!enabled(edit))throw Error('زر تعديل الطالب غير متاح مؤقتاً؛ لم يتم الحفظ');
  edit.click();
  await delay(700);
  await waitFor(()=>{abort();return editMode()&&enabled(buttonFor(editLabel))&&textFor(0)&&textFor(5);},15000).catch(e=>{if(e.paused)throw e;throw Error('فتح نموذج تعديل الطالب: '+e.message);});
  // Blazor can render the edit button before replacing the previous form values.
  // Wait for the selected row's full identity, never write into a stale form.
  try{await waitFor(()=>{abort();return editMode()&&updateFormIdentity(r)&&strictName(str(textFor(4).value)+' '+str(textFor(5).value),old.mother)&&digits(selectionLabel('year'))===digits(old.year)&&section(selectionLabel('section'))===section(old.section);},10000);}
  catch(e){if(e.paused)throw e;throw Error('نموذج التعديل لم يستقر على بيانات السجل المختار؛ لم يتم الحفظ. '+e.message);}
  if(!updateFormIdentity(r))return await deferEdit(i,'أحد حقول الاسم الرباعي غير مطابق داخل نموذج التعديل — لم يتم الحفظ');
  const oldMother=str(textFor(4).value),oldMotherFather=str(textFor(5).value);
  const oldYear=selectionLabel('year'),oldSection=selectionLabel('section');
  if(!strictName(oldMother+' '+oldMotherFather,old.mother)||digits(oldYear)!==digits(old.year)||section(oldSection)!==section(old.section))return await deferEdit(i,'بيانات النموذج لا تطابق السجل الذي تم فحصه — لم يتم الحفظ');
  // The official roster's section is authoritative for existing affiliation.
  // The edit checkbox can be out of sync with the stored row.
  const officialAff=section(old.section)==='ض';
  if(officialAff){affiliated.add(k);officialAffiliated.add(k);}
  const wanted=officialAff||isAffiliated(r),target=wanted?'ض':r[8];
  const preserved=preservedFormValues(),changes=[];
  if(!strictName(oldMother,r[4]))changes.push(changeNote('اسم الأم',oldMother,r[4]));
  if(!strictName(oldMotherFather,r[5]))changes.push(changeNote('اسم أب الأم',oldMotherFather,r[5]));
  if(digits(oldYear)!==digits(r[6]))changes.push(changeNote('سنة التولد',oldYear,r[6]));
  if(section(oldSection)!==section(target))changes.push(changeNote('الشعبة',oldSection,target));
  if(!changes.length)throw Error('لم يظهر اختلاف مؤكد داخل النموذج؛ أعد مطابقة السجل قبل الحفظ');
  // Only correct the approved source fields. Do not refill name,
  // exam number, branch, gender or any other existing field/preset.
  if(!strictName(oldMother,r[4]))await fill(4,r[4]);
  if(!strictName(oldMotherFather,r[5]))await fill(5,r[5]);
  if(digits(oldYear)!==digits(r[6]))await choose('year',await resolveField(r,'year'));
  if(checkbox().checked!==wanted)await setAffiliation(wanted);
  if(section(selectionLabel('section'))!==section(target)){
    if(wanted){const label=findLabel(liveOptions('section'),'ض','section');if(!label)throw Error('لم تظهر شعبة الانتساب بعد مزامنة النموذج؛ لم يتم الحفظ');await choose('section',label);}
    else await choose('section',await resolveField(r,'section'));
  }
  await waitFor(()=>{abort();return section(selectionLabel('section'))===section(target)&&checkbox().checked===wanted;},10000);
  const p={rows,old,target,wanted,preserved,changes};
  verifyUpdateForm(r,p);
  return p;
}
async function verifyUpdatedRoster(r,p){
  // A save is sent exactly once. Confirm the roster, not the button label:
  // the site may retain edit mode or refresh the list asynchronously.
  let last='لم تظهر بيانات التعديل في القائمة';
  for(let attempt=0;attempt<3;attempt++){
    guardSession();
    try{
      if(attempt>0)await openForm(false);
      const after=await collectList(false,false),hits=sameName(r,after);
      if(hits.length===1){
        const actual=hits[0];
        if(strictName(actual.name,full(r))&&strictName(actual.mother,mother(r))&&digits(actual.year)===digits(r[6])&&section(actual.section)===section(p.target)&&engine.replacementConfirmed(p.rows,after,p.old,actual))return after;
      }
      last='لم يتأكد تحديث السجل مع ثبات الرقم الامتحاني والعدد وبقية السجلات';
    }catch(e){last=e.message;}
    if(attempt<2)await delay(1200);
  }
  throw Error('التحقق بعد إرسال التعديل: '+last+'؛ لم يُعد إرسال الحفظ');
}
function batchProgress(){if(batch)tick(batch.ids.filter(resolved).length,batch.ids.length);}
async function run(){
  if(busy||confirming||restoreDecision||terminated||terminateRequested||(!batch&&!selected.size))return;
  if(orphanUncertain.length){log('يوجد حفظ غير مؤكد لسجل خارج الصف الحالي؛ يمنع الإدخال حتى المراجعة.');return;}
  if(restoreBlocked){log('تغيرت سجلات الدفعة المحفوظة؛ راجع الصف أولاً.');return;}
  if(setupNeeded||!settingsValid()){setupNeeded=true;log('أكمل إعدادات الصف ومعلومات الطلبة أولاً.');return;}
  const ids=batch?[...batch.ids]:[...selected].sort((a,b)=>a-b);
  cancelled=false;startedAt=Date.now();entering=true;operation='match';$('studentName').textContent='';collapseCurtain();running(true);tick(0,ids.length);let active=-1,saveClicked=false;
  try{
    await preflight(true).catch(e=>{if(e.paused)throw e;throw Error('إعادة مطابقة الدفعة قبل الحفظ: '+e.message);});abort();
    const pending=ids.filter(i=>!resolved(i));
    const conflict=pending.find(i=>!readyToWrite(i)&&!deferReview(i)&&!engine.canDefer(audit.get(i),validate(students[i]),uncertain.has(key(students[i])),finished.has(key(students[i]))));
    if(conflict!==undefined)throw Error(full(students[conflict])+' — '+(status.get(conflict)||'يحتاج مراجعة')+'؛ راجع المطابقة قبل التسجيل.');
    if(!pending.length){lastCompletedIds=ids;batch=null;tick(ids.length,ids.length);log('جميع الطلاب المحددين مسجلون ومطابقون.');return;}
    const groups=new Map();
    for(const i of pending){const s=scopeCache.get(key(students[i]));if(s){const label=s.sex+' / '+s.branch;groups.set(label,(groups.get(label)||0)+1);}}
    const aff=pending.filter(i=>isAffiliated(students[i])).length;
    const fixed=fields.filter(k=>config[k]?.fixed).map(k=>labels[k]+': '+config[k].label).join('، ')||'لا توجد قيم مثبتة';
    const newCount=pending.filter(i=>audit.get(i)==='new').length,updateCount=pending.filter(i=>audit.get(i)==='update').length,ready=newCount+updateCount;
    if(!ready){log('لا يوجد طالب محدد جاهز للإضافة أو التحديث؛ الحالات المتبقية للمراجعة فقط.');return;}
    operation='confirm';confirming=true;
    const approved=await ask('المدرسة: '+schoolLabel+'\nالصف: '+stageLabel+'\nالوجهة في الدفتر: '+([...groups].map(([k,n])=>k+' — '+n).join('، ')||'لا توجد وجهة مؤكدة')+'\nالمحددون غير المطابقين: '+pending.length+' | جاهزون للإضافة: '+newCount+' | يحتاجون تحديثاً: '+updateCount+' | للمراجعة: '+(pending.length-ready)+'\nمنتسب: '+aff+' | غير منتسب: '+(pending.length-aff)+'\nالقيم المثبتة: '+fixed+'\nتم فحص القيم المثبتة للمجموعات المكتملة. سنة التولد والشعبة من EMIS. أنت المسؤول عن اختيار الصف المصدر والفرع الوجهة. تحقق من الاختيارين ثم أكد الإضافة والتحديث. سيُعدّل السجل الموجود فقط عند تطابق حقول الاسم الرباعي، مع الحفاظ على الرقم الامتحاني والانتساب.');
    confirming=false;
    if(!approved){log('أُلغي التأكيد؛ لم يُرسل أي طلب حفظ.');return;}
    abort();batch={ids};operation='register';batchProgress();
    for(const i of batch.ids){
      abort();active=i;saveClicked=false;let r=students[i],k=key(r);
      requireSafeBatch();
      if(resolved(i)||deferReview(i)){selected.delete(i);batchProgress();continue;}
      const problem=validate(r);
      if(engine.canDefer(audit.get(i),problem,uncertain.has(k),finished.has(k))){
        status.set(i,'مؤجل لنقص البيانات — '+problem);batchProgress();continue;
      }
      if(problem||!readyToWrite(i))throw Error(full(r)+' — '+(problem||status.get(i)||'تحتاج مراجعة'));
      if(audit.get(i)==='update'){
        $('studentName').textContent=full(r);log('جارٍ التحقق من الاسم الرباعي وتحديث السجل الموجود');
        const p=await prepareUpdate(i).catch(e=>{if(e.paused)throw e;throw Error('تهيئة التعديل قبل الإرسال: '+e.message);});
        if(!p){batchProgress();render();continue;}
        abort();inFlight=sid(r);await persistBeforeSave().catch(e=>{throw Error('تثبيت نقطة الاستئناف قبل التعديل: '+e.message);});abort();requireSafeBatch();verifyUpdateForm(r,p);
        const save=buttonFor(editLabel);if(!enabled(save))throw Error('زر تعديل البيانات غير متاح');
        // Blazor invokes this exact success alert before refreshing the form.
        // Do not intercept confirmations, errors, or other site alerts.
        const originalAlert=window.alert;
        const editAlert=function(message){if(strictText(message).replace(/[.!]+$/,'')==='تم تعديل بيانات الطالب بنجاح')return;return originalAlert.apply(window,arguments);};
        window.alert=editAlert;
        let after;
        try{saveClicked=true;save.click();after=await verifyUpdatedRoster(r,p);}
        finally{if(window.alert===editAlert)window.alert=originalAlert;}
        groupLists.set(activeScope,after);inFlight='';audit.set(i,'updated');saveClicked=false;finished.add(k);uncertain.delete(k);blocked.delete(k);
        const note='تم التحديث — '+p.changes.join('؛ ')+(p.wanted?'؛ انتساب (ض)؛ شعبة EMIS: '+(r[8]||'غير محددة'):'');
        updateNotes.set(k,note);status.set(i,note);selected.delete(i);batchProgress();render();continue;
      }
      status.set(i,'جارٍ التعبئة');$('studentName').textContent=full(r);log(`جارٍ إدخال البيانات — متبقٍ ${selected.size}`);
      let {ready,rows,ex}=await prepare(r);abort();if(totalCount()!==rows.length)throw Error('تغير العدد الكلي قبل الحفظ؛ أعد الاستئناف');
      if(!ready||sameName(r,rows).length){classify(i,rows);if(!resolved(i)&&!deferReview(i))throw Error('تغيرت نتيجة المطابقة؛ أعد الفحص قبل أي كتابة');batchProgress();render();continue;}
      verifyForm(r,ex);let save=buttonFor('حفظ البيانات');if(!enabled(save))throw Error('زر الحفظ غير متاح');abort();
      inFlight=sid(r);await persistBeforeSave();abort();requireSafeBatch();verifyForm(r,ex);if(totalCount()!==rows.length)throw Error('تغيرت القائمة قبل الحفظ');
      const liveSave=buttonFor('حفظ البيانات');if(!enabled(liveSave))throw Error('تغير زر الحفظ؛ أعد الفحص');
      saveClicked=true;liveSave.click();
      await waitFor(()=>totalCount()===rows.length+1,22000);
      const after=await collectList(false,false),actual=matches(r,after,ex.year);
      if(actual.length!==1||(section(actual[0].section)!=='ض'&&section(actual[0].section)!==section(ex.section))||!engine.insertionConfirmed(rows,after,actual[0]))throw Error('لم يتأكد حفظ طالب واحد جديد مع بقاء جميع السجلات السابقة دون تغيير؛ توقف للتحقق');
      groupLists.set(activeScope,after);inFlight='';audit.set(i,'saved');
      saveClicked=false;finished.add(k);if(section(actual[0].section)==='ض')affiliated.add(k);status.set(i,section(actual[0].section)==='ض'?'حُفظ — انتساب (ض)؛ شعبة EMIS: '+(r[8]||'غير محددة'):'حُفظ — شعبة '+actual[0].section);selected.delete(i);batchProgress();await delay(500);
    }
    active=-1;saveClicked=false;
    await preflight().catch(e=>{if(e.paused)throw e;throw Error('الفحص النهائي للدفعة: '+e.message);});
    const remaining=batch.ids.filter(i=>!resolved(i)&&!deferReview(i));
    if(remaining.length){
      if(remaining.some(i=>{const r=students[i];return !engine.canDefer(audit.get(i),validate(r),uncertain.has(key(r)),finished.has(key(r)));}))throw Error('لم يؤكد الفحص النهائي كل السجلات؛ لا تُغلق الدفعة');
      for(const i of remaining)status.set(i,'مؤجل لنقص البيانات — '+validate(students[i]));
      batchProgress();$('studentName').textContent='';
      log('اكتملت إضافة السجلات الجاهزة. بقي '+remaining.length+' طالباً مؤجلاً لنقص البيانات. صحح بياناتهم في EMIS ثم حدّث طلاب الصف واستأنف الدفعة.');
      return;
    }
    let count=batch.ids.length,saved=batch.ids.filter(i=>audit.get(i)==='saved').length,updated=batch.ids.filter(i=>audit.get(i)==='updated').length,existing=batch.ids.filter(i=>audit.get(i)==='existing').length;
    batchProgress();lastCompletedIds=[...batch.ids];batch=null;$('studentName').textContent='';log(`انتهت الدفعة: ${count} | أُضيف ${saved} | حُدّث ${updated} | موجود مسبقاً ${existing} | للمراجعة ${count-saved-updated-existing}.`);
  }catch(e){
    checked=false;
    if(active>=0){let k=key(students[active]);if(saveClicked){uncertain.add(k);audit.set(active,'uncertain');status.set(active,'نتيجة حفظ غير مؤكدة — راجع الموقع');}else if(selected.has(active)&&!finished.has(k))status.set(active,'متوقف — '+e.message);}
    batchProgress();log(`${cancelled?'إيقاف مؤقت':'توقف'}: ${e.message} | متبقٍ ${(batch?.ids||ids).filter(i=>!resolved(i)&&!deferReview(i)).length}. اضغط استئناف الإضافة لإعادة الفحص ومتابعة الدفعة.${saveClicked?' الحفظ غير المؤكد لن يُعاد تلقائياً.':''}`);
  }finally{if(!saveClicked&&inFlight){inFlight='';}confirming=false;entering=false;operation='idle';running(false);render();$('progressPanel').hidden=nativeMode;}
}
window.emisNotebookImport = (rows,scope,saved,gradeLabel,schoolName) => {
  if(busy||confirming||pendingPrompt||terminated||terminateRequested)return 'busy';
  if(typeof scope!=='string'||!scope.trim()||typeof gradeLabel!=='string'||!norm(gradeLabel))return 'invalid';
  if(!engine.scopedRows(rows,gradeLabel))return 'scope-mismatch';
  if(rows.some(r=>!Array.isArray(r)||!validId(sid(r)))||new Set(rows.map(sid)).size!==rows.length)return 'invalid-ids';
  if(new Set(rows.map(key)).size!==rows.length)return 'duplicate';
  if(stageKey&&stageKey!==scope&&(batch||acknowledged!==checkpoint()))return 'unsaved';
  const previous=stageKey===scope?JSON.parse(checkpoint()):saved;
  restoreDecision=false;terminated=false;terminateRequested=false;
  stageKey=scope;stageLabel=gradeLabel;schoolLabel=schoolName||'';mixedSchool=engine.mixedRoster(rows,schoolLabel);history=[];operation='idle';clearOptionScope();settingsMessage='اختر الجنس والفرع ثم اضغط معلومات الطلبة.';batch=null;lastCompletedIds=[];orphanUncertain=[];restoreBlocked=false;missingIds=[];inFlight='';acknowledged='';
  finished.clear();uncertain.clear();for(const k of Object.keys(config))delete config[k];invalidateAudit();
  selected.clear();
  affiliated.clear();
  blocked.clear();
  status.clear();updateNotes.clear();manualReview.clear();officialAffiliated.clear();
  scopeCache.clear();
  students=rows.sort((a,b)=>compareStudent(a,b)||cmp.compare(mother(a),mother(b))||cmp.compare(sid(a),sid(b)));
  if(previous?.v===1&&previous.scope===scope){
    Object.assign(config,engine.presetRules(previous.config));
    for(const k of fields){const rule=config[k];if(rule?.label&&k==='branch')rule.fixed=true;else if(rule?.label&&!rule.fixed&&!(k==='sex'&&mixedSchool))delete config[k];}
    if(mixedSchool&&config.sex)config.sex.fixed=false;
    const byId=new Map(students.map((r,i)=>[sid(r),i]));
    for(const id of Array.isArray(previous.confirmed)?previous.confirmed:[])if(byId.has(id))finished.add(key(students[byId.get(id)]));
    for(const id of Array.isArray(previous.aff)?previous.aff:[])if(byId.has(id))affiliated.add(key(students[byId.get(id)]));
    for(const id of [...new Set([...(Array.isArray(previous.uncertain)?previous.uncertain:[]),previous.inFlight])].filter(validId)){if(byId.has(id))uncertain.add(key(students[byId.get(id)]));else orphanUncertain.push(id);}
    if(Array.isArray(previous.plan)&&previous.plan.length){
      missingIds=previous.plan.filter(id=>!byId.has(id));restoreBlocked=missingIds.length>0;
      const ids=[...new Set(previous.plan.filter(id=>byId.has(id)).map(id=>byId.get(id)))].sort((a,b)=>a-b);
      batch={ids};restoreDecision=true;for(const i of ids)selected.add(i);
    }
  }
  students.forEach((row,i)=>{
    if (finished.has(key(row))) status.set(i,'مسجل في هذه الجلسة');
    if (uncertain.has(key(row))) status.set(i,'حفظ غير مؤكد — راجع الموقع');
  });
  tick(0,batch?Math.max(1,batch.ids.length+missingIds.length):1);
  log(batch?'توجد دفعة محفوظة. اختر الاستئناف أو الإيقاف النهائي؛ لن يبدأ الحفظ تلقائياً.':`تم جلب ${students.length} طالباً بالترتيب الأبجدي. سجلات تحتاج مراجعة: ${students.filter(r=>validate(r)).length}.`);
  refreshOptions();render();window.emisNotebookShowTools();
  return 'ok';
};
window.emisNotebookReport=()=>JSON.stringify({checked,scope:stageKey,rows:students.map((r,i)=>[full(r),mother(r),r[6],r[8],notebookSection(r),status.get(i)||validate(r)||'لم يُفحص']),outside:outside.map(r=>[r.name,r.mother,r.year,r.section,'','موجود في الدفتر خارج قائمة EMIS المقارنة'])});
// Explicit allowlisted actions for the native Flutter overlay. There is no
// generic JavaScript, edit, delete, swap or record-identity mutation action.
window.emisNotebookSetNativeMode=value=>{
  guardSession();
  if(typeof value!=='boolean')return 'invalid';
  if(busy||confirming||pendingPrompt||terminated||terminateRequested)return 'busy';
  if(nativeMode!==value){nativeMode=value;clearOptionScope();invalidateAudit();scopeCache.clear();render();}
  if(nativeMode){$('panel').hidden=true;$('progressPanel').hidden=true;}
  else {$('panel').hidden=true;$('progressPanel').hidden=true;}
  return 'ok';
};
window.emisNotebookSnapshot=()=>{
  guardSession();
  return JSON.stringify({scope:stageKey,stageLabel,settingsReady:settingsReady(),settingsMessage,checked,busy,confirming:confirming||!!pendingPrompt,entering,batch:!!batch,
    mixedSchool,setupNeeded,operation,history,restoreDecision,terminateRequested,terminated,completed:lastCompletedIds.length>0&&!batch,settingsValid:settingsValid(),
    selected:selected.size,progress:Number($('progress').value),total:Number($('progress').max),
    current:$('studentName').textContent,log:$('log').textContent,metrics:$('metrics').textContent,
    stats:$('stats').textContent,sections:$('sectionStats').textContent,
    prompt:pendingPrompt?{id:pendingPrompt.id,kind:pendingPrompt.kind,message:pendingPrompt.message,options:pendingPrompt.options,suggestion:pendingPrompt.suggestion}:null,
    fields:fields.map(k=>({key:k,title:labels[k],options:settingOptions(k),label:config[k]?.label||'',fixed:config[k]?.fixed===true})),
    rows:students.map((r,i)=>({id:sid(r),name:full(r),year:r[6],section:r[8],target:notebookSection(r),selected:selected.has(i),aff:isAffiliated(r),canAff:canAff(i),gender:r[9],resolved:resolved(i),kind:audit.get(i)|| (validate(r)?'incomplete':'unchecked'),status:status.get(i)||validate(r)||'لم يُفحص'}))});
};
window.emisNotebookCommand=cmd=>{
  guardSession();
  if(!cmd||typeof cmd!=='object'||!stageKey||cmd.scope!==stageKey)return 'invalid';
  if(cmd.action==='answer')return answerNative(cmd.id,cmd.value);
  if(cmd.action==='terminate'){requestTermination();return 'ok';}
  if(terminated||terminateRequested)return 'busy';
  if(cmd.action==='stop'){
    if(pendingPrompt)answerNative(pendingPrompt.id,null);
    if(busy)$('stop').click();
    return 'ok';
  }
  if(busy||confirming||pendingPrompt)return 'busy';
  if(!nativeMode)return 'visible';
  if(cmd.action==='resumeRestored'){if(!restoreDecision)return 'invalid';restoreDecision=false;initialWorkflow();return 'ok';}
  if(restoreDecision)return 'decision';
  if(cmd.action==='init'){initialWorkflow();return 'ok';}
  if(cmd.action==='finishSettings'){finishSettings();return 'ok';}
  if(cmd.action==='scan'&&cmd.autoSelect===true){scanOnly(true);return 'ok';}
  if(cmd.action==='rule')return applyRule(cmd.key,cmd.label,cmd.fixed);
  if(cmd.action==='allReady'){if(batch)return 'busy';selected.clear();students.forEach((r,i)=>{if(readyToWrite(i))selected.add(i);});render();return 'ok';}
  const buttons={scan:'scan',start:'run',loadOptions:'loadOptions',resetPrefs:'resetPrefs',resetBatch:'resetBatch',all:'all',none:'none',affAll:'affAll',affNone:'affNone'};
  if(Object.prototype.hasOwnProperty.call(buttons,cmd.action)){
    const b=$(buttons[cmd.action]);if(!b||b.disabled)return 'unavailable';
    b.click();return 'ok';
  }
  if(batch)return 'busy';
  if(cmd.action==='row'){
    const i=students.findIndex(r=>sid(r)===cmd.id);if(i<0||resolved(i)||typeof cmd.value!=='boolean')return 'invalid';
    if(cmd.field==='selected'){if(cmd.value)selected.add(i);else selected.delete(i);}
    else if(cmd.field==='aff'){if(!canAff(i))return 'invalid';setRowAff(i,cmd.value);}else return 'invalid';
    render();return 'ok';
  }
  return 'invalid';
};
$('run').onclick=run;refreshOptions();render();
})();
