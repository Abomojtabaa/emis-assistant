(()=>{'use strict';
if(location.origin!=='https://edustd.ur.gov.iq'||!/^\/studentssch\/?$/.test(location.pathname))return;
const previous=document.getElementById('emis-bridge-host');
if(previous){previous.shadowRoot.getElementById('launch').click();return;}
const S={sex:'SexId',branch:'AccId',year:'Birth',nation:'NationalityId',eligible:'CancelReasonId',religion:'ReligionId',lang:'StdLangId',vision:'BlindId',fail:'FailerId',section:'SectionId'};
const str=v=>String(v??'').trim(), digits=s=>str(s).replace(/[٠-٩]/g,c=>String(c.charCodeAt(0)-1632)).replace(/[۰-۹]/g,c=>String(c.charCodeAt(0)-1776));
const norm=s=>digits(s).normalize('NFKC').replace(/[\u0640\u064b-\u065f\u0670\u200e\u200f]/g,'').replace(/[أإآٱ]/g,'ا').replace(/ى/g,'ي').replace(/\s+/g,' ').trim();
const stage=s=>{let n=norm(s);return /^(الثالث|3)(\s|$)/.test(n)&&!n.includes('ابتدائي')&&(!n.includes('اعدادي'))?3:/^(السادس|6)(\s|$)/.test(n)&&!n.includes('ابتدائي')&&!n.includes('متوسط')?6:0;};
const section=s=>norm(s).replace(/^شعب[ةه]\s*/,'').replace(/^\s*[(:-]\s*|\s*[)]\s*$/g,'').replace(/ه‍/g,'ه').trim();
const isAffiliated=r=>affiliated.has(key(r));
const notebookSection=r=>isAffiliated(r)?'ض':r[8];
const cmp=new Intl.Collator('ar',{sensitivity:'base',numeric:true});
const full=r=>r.slice(0,4).join(' '), mother=r=>r.slice(4,6).join(' '), key=r=>[norm(full(r)),norm(mother(r)),r[6],stage(r[7])].join('|');
const delay=ms=>new Promise(r=>setTimeout(r,ms));
let cancelled=false,busy=false,students=[],selected=new Set(),finished=new Set(),uncertain=new Set(),affiliated=new Set(),blocked=new Set(),batch=null;
function validate(r,allowMissingSection=false){if(r.length<9||r.slice(0,6).some(v=>!str(v)))return 'اسم ناقص';if(!/^\d{4}$/.test(r[6]))return 'سنة تولد غير صالحة';if(!stage(r[7]))return 'صف غير مدعوم';if(!allowMissingSection&&!section(r[8]))return 'شعبة مفقودة';return '';}
const host=document.createElement('div');host.id='emis-bridge-host';host.style.cssText='position:fixed;z-index:2147483647;bottom:18px;left:18px;direction:rtl;';document.documentElement.append(host);const root=host.attachShadow({mode:'open'});
root.innerHTML=`<style>:host{font-family:Cairo,sans-serif;color:var(--nb-ink,#0f172a)}*{box-sizing:border-box}button,input{font:inherit}button{border:0;border-radius:8px;padding:10px 14px;background:#7e22ce;color:white;cursor:pointer;font-weight:bold}button:disabled{opacity:.45;cursor:not-allowed}button.secondary{background:#e8eff1;color:#173b4b}button.stop{background:#a63e35}#panel{background:var(--nb-card,white);border:1px solid var(--nb-line,#ddd);border-radius:22px;box-shadow:0 10px 40px #0003;width:min(760px,calc(100vw - 36px));max-height:86vh;overflow:auto;padding:16px;font-size:14px}#panel[hidden]{display:none}header{display:flex;justify-content:space-between;align-items:center;gap:8px}h2{margin:0;font-size:19px}p{line-height:1.6;margin:10px 0}.bar{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin:10px 0}.log{white-space:pre-wrap;overflow-wrap:anywhere;background:var(--nb-field,#f8fafc);border-radius:8px;padding:10px;max-height:125px;overflow:auto;line-height:1.6}.table{max-height:270px;overflow:auto;border:1px solid #dbe5e7;border-radius:7px}table{border-collapse:collapse;width:100%;font-size:13px}td,th{padding:7px;border-bottom:1px solid #e5ecee;text-align:right}th{background:#e7f0f1;position:sticky;top:0}input[type=search]{padding:8px;border:1px solid #bacbd0;border-radius:7px}input[type=number]{padding:8px;width:110px}#launch{box-shadow:0 3px 12px #0003}progress{width:100%;height:12px}small{color:#526a72}.warn{color:#9c322b;font-weight:bold}th,td,dialog,input{background:var(--nb-card,white);color:var(--nb-ink,#0f172a)}th,button.secondary{color:var(--nb-accent,#7e22ce);background:var(--nb-soft,#f3e8ff)}dialog{border:none;border-radius:20px;font-family:Cairo,sans-serif}button{border-radius:14px}.warn,small{color:var(--nb-muted,#475569)}</style><button id="launch">طلاب EMIS</button><section id="panel" hidden><header><h2>جسر الدفتر الإلكتروني | تسجيل الطلاب</h2><button id="hide" class="secondary">طي</button></header><p>راجع المدرسة والأسماء قبل الإضافة.</p><div class="bar"><input id="search" type="search" placeholder="البحث بالاسم أو الشعبة"></div><p id="info">اختر الصف من الشريط العلوي.</p><div class="bar"><button id="all" class="secondary">تحديد الكل</button><button id="none" class="secondary">إلغاء التحديد</button><button id="affAll" class="secondary">الكل انتساب</button><button id="affNone" class="secondary">الكل غير منتسب</button><button id="scan" class="secondary" disabled>فحص المسجلين سابقاً</button><button id="run" disabled>إضافة الطلاب المختارين</button><button id="resetBatch" class="secondary" hidden>إنهاء الدفعة الحالية</button></div><div class="table"><table><thead><tr><th>اختيار</th><th>اسم الطالب</th><th>التولد</th><th>شعبة EMIS</th><th>انتساب</th><th>شعبة الدفتر</th><th>الحالة</th></tr></thead><tbody id="rows"></tbody></table></div><p class="warn">الانتساب اختياري للصفين. المنتسب: الشعبة النهائية «ض». غير المنتسب: شعبة EMIS الأصلية. افتراضياً جميع الطلاب غير منتسبين؛ حدد الانتساب قبل البدء. عند غياب الشعبة يمكن تسجيل الطالب منتسباً فقط؛ اختر الانتساب ثم تحديد الكل.</p><div class="bar"><button id="stop" class="stop" disabled>إيقاف مؤقت</button></div><progress id="progress" value="0" max="1"></progress><div id="log" class="log" role="status">جاهز.</div></section>`;
const $=id=>root.getElementById(id), log=t=>{$('log').textContent=t;}, tick=(n,m)=>{$('progress').max=Math.max(1,m);$('progress').value=n;};
$('launch').onclick=()=>{$('panel').hidden=false;$('launch').hidden=true;};$('hide').onclick=()=>{$('panel').hidden=true;$('launch').hidden=false;};$('stop').onclick=()=>{cancelled=true;log('طُلب الإيقاف. إن أُرسل الحفظ ننتظر التحقق منه، وإلا نتوقف قبل الحفظ.');$('stop').disabled=true;};
$('launch').click();
window.emisNotebookBusy=()=>busy || !!batch;
function running(v){busy=v;$('stop').disabled=!v;for(const id of ['all','none','search','affAll','affNone','scan','resetBatch'])if($(id))$(id).disabled=v;if($('run'))$('run').disabled=v||!selected.size;if(!v)render();}
function abort(){if(cancelled){let e=Error('تم الإيقاف بطلب المستخدم');e.paused=true;throw e;}}
function ask(message){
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
const canAff=i=>{let r=students[i],k=key(r);return !validate(r,true)&&!finished.has(k)&&!uncertain.has(k)&&!blocked.has(k);};
const eligible=i=>canAff(i)&&!validate(students[i],isAffiliated(students[i]));
function setRowAff(i,v){let r=students[i],k=key(r);if(v)affiliated.add(k);else affiliated.delete(k);if(!eligible(i))selected.delete(i);if(!finished.has(k)&&!blocked.has(k)&&!uncertain.has(k))status.delete(i);}
function render(){
  const q=norm($('search').value),body=$('rows'),locked=busy||!!batch;body.replaceChildren();
  for(let i=0;i<students.length;i++){
    let r=students[i],k=key(r),problem=validate(r,isAffiliated(r)),st=status.get(i)||problem||'جاهز';
    if(q&&!norm(full(r)+' '+r[8]+' '+notebookSection(r)).includes(q))continue;
    let tr=document.createElement('tr');
    const cell=val=>{let c=document.createElement('td');c.textContent=val;tr.append(c);};
    const check=(value,disabled,label,change)=>{let td=document.createElement('td'),box=document.createElement('input');box.type='checkbox';box.checked=value;box.disabled=disabled;box.setAttribute('aria-label',label);box.onchange=()=>{change(box.checked);render();};td.append(box);tr.append(td);};
    check(selected.has(i),locked||!eligible(i),'اختيار '+full(r),v=>v?selected.add(i):selected.delete(i));
    for(const val of [full(r),r[6],r[8]])cell(val);
    check(isAffiliated(r),locked||!canAff(i),'انتساب '+full(r),v=>setRowAff(i,v));
    cell(notebookSection(r));cell(st);body.append(tr);
  }
  for(const id of ['all','none','affAll','affNone'])$(id).disabled=locked;
  $('scan').disabled=locked||!students.length;
  $('resetBatch').hidden=!batch;$('resetBatch').disabled=busy;
  $('run').disabled=busy||(!batch&&!selected.size);$('run').textContent=batch?'استئناف الإضافة':'إضافة الطلاب المختارين';
  $('info').textContent=students.length?`الصف: ${stage(students[0][7])===3?'الثالث متوسط':'السادس إعدادي'} | العدد: ${students.length} | المحدد: ${selected.size} | المنتسبون المحددون: ${[...selected].filter(i=>isAffiliated(students[i])).length} | المسجلون: ${students.filter(r=>finished.has(key(r))).length} | للمراجعة: ${students.filter(r=>blocked.has(key(r))||uncertain.has(key(r))).length}`:'اختر الصف من الشريط العلوي.';
}
$('search').oninput=render;
$('all').onclick=()=>{if(busy||batch)return;students.forEach((r,i)=>{if(eligible(i))selected.add(i);});render();};
$('none').onclick=()=>{if(busy||batch)return;selected.clear();render();};
function bulkAffiliation(v){if(busy||batch)return;students.forEach((r,i)=>{if(canAff(i))setRowAff(i,v);});render();}
$('affAll').onclick=()=>bulkAffiliation(true);$('affNone').onclick=()=>bulkAffiliation(false);
$('resetBatch').onclick=async()=>{if(busy||!batch)return;if(!await ask('إنهاء الدفعة الحالية؟ السجلات المحفوظة تبقى في الدفتر ولن تُحذف.'))return;batch=null;tick(0,1);log('أُنهِيَت الدفعة. يمكن تعديل الاختيار والانتساب ثم بدء دفعة جديدة.');render();};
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
async function choose(k,label){abort();let el=await waitFor(()=>{let e=selectFor(k);return enabled(e)&&e;});let o=optFor(el,label,k==='section');if(el.value!==o.value){setNative(el,o.value);await delay(650);}await waitFor(()=>{let e=selectFor(k);return e.value===optFor(e,label,k==='section').value;},7000);}
async function fill(i,val){abort();let el=await waitFor(()=>{let e=textFor(i);return enabled(e)&&e;});if(el.value!==val){el.focus();setNative(el,val);el.blur();await delay(450);}await waitFor(()=>textFor(i).value===val,7000);}
const expected=r=>({sex:'ذكر',branch:stage(r[7])===3?'متوسط':'علمي',year:r[6],nation:'العراق',eligible:'يحق له الاشتراك',religion:'مسلم',lang:'اللغة الفرنسية',vision:'سليم',fail:'لا يوجد رسوب',section:notebookSection(r)});
function verifyForm(r){let ex=expected(r);for(const [k,label] of Object.entries(ex)){let el=selectFor(k),selectedOpt=el.selectedOptions[0];if(!selectedOpt||(k==='section'?section(selectedOpt.textContent)!==section(label):norm(selectedOpt.textContent)!==norm(label)))throw Error('قيمة غير مطابقة قبل الحفظ: '+k+' — المطلوب '+label+'، الحالي '+(selectedOpt?.textContent||'فارغ'));}for(let i=0;i<6;i++)if(textFor(i).value!==r[i])throw Error('أحد حقول الاسم لم يثبت بعد التعبئة');if(checkbox().checked!==isAffiliated(r))throw Error('حالة الانتساب غير مطابقة');}
function listTable(){let tables=controls('table').filter(t=>{let h=Array.from(t.querySelectorAll('thead th')).map(x=>norm(x.textContent));return h.includes(norm('اسم الطالب'))&&h.includes(norm('اسم الأم'))&&h.includes(norm('الشعبة'));});let editable=tables.filter(t=>{let h=Array.from(t.querySelectorAll('thead th')).map(x=>norm(x.textContent));return h.includes('تعديل')&&h.includes('حذف');});let t=unique(editable.length?editable:tables,'جدول الطلاب');let h=Array.from(t.querySelectorAll('thead th')).map(x=>norm(x.textContent));let idx=x=>h.indexOf(norm(x));let a=idx('اسم الطالب'),b=idx('اسم الأم'),c=idx('التولد'),d=idx('الشعبة');if([a,b,c,d].some(i=>i<0))throw Error('عناوين جدول الدفتر غير مطابقة');return Array.from(t.querySelectorAll('tbody tr')).map(tr=>Array.from(tr.querySelectorAll('td'))).filter(td=>td.length>Math.max(a,b,c,d)).map(td=>({name:td[a].textContent,mother:td[b].textContent,year:digits(td[c].textContent),section:td[d].textContent}));}
function matches(r,rows=listTable()){return rows.filter(x=>norm(x.name)===norm(full(r))&&norm(x.mother)===norm(mother(r))&&x.year===r[6]);}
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
  return await waitFor(()=>{if(allowStop)abort();let pg=pager(),rows=listTable(),total=totalCount();if(!check(pg,rows,total)){previous=null;return false;}let sig=JSON.stringify([pg?.current??1,total,rows]);if(sig!==previous){previous=sig;stableAt=Date.now();return false;}return Date.now()-stableAt>=650?{pg,rows,total}:false;},ms);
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
    if(!state.pg||disabledPage(state.pg.next)){if(all.length!==total)throw Error(`قائمة الدفتر غير مكتملة: ${all.length} من ${total}`);return all;}
    if(all.length===total)throw Error('توجد صفحة إضافية رغم اكتمال العدد؛ أعد الفحص');
    state=await movePage(state,'next',allowStop);
  }throw Error('تجاوز حد صفحات الدفتر');
}
async function openList(r){
  let search=controls('input').find(e=>norm(e.placeholder).includes(norm('ابحث عن الطالب')));
  if(search&&str(search.value))throw Error('امسح البحث الموجود في صفحة الدفتر قبل الفحص أو التسجيل');
  let ex=expected(r);await choose('sex',ex.sex);await choose('branch',ex.branch);abort();
  let info=await waitFor(()=>{let e=buttonFor('معلومات الطلبة');return enabled(e)&&e;});info.click();
  await delay(1100);await waitFor(()=>{let b=buttonFor('حفظ البيانات');return enabled(b)&&b;},20000);
  return await collectList(true);
}
function classify(i,rows){
  let r=students[i],k=key(r),exact=matches(r,rows),same=sameName(r,rows);
  if(exact.length===1&&same.length===1){
    finished.add(k);blocked.delete(k);uncertain.delete(k);selected.delete(i);
    let actual=str(exact[0].section);
    if(!status.get(i)?.startsWith('حُفظ'))status.set(i,'موجود مسبقاً — شعبة '+actual+(section(actual)!==section(notebookSection(r))?' (تختلف عن المطلوبة؛ لم يُعدّل)':''));
    return 'existing';
  }
  if(same.length||exact.length){blocked.add(k);selected.delete(i);status.set(i,'تشابه أو تكرار اسم — مراجعة يدوية، لم يُضف');return 'conflict';}
  if(uncertain.has(k)){selected.delete(i);status.set(i,'حفظ غير مؤكد — راجع الموقع يدوياً');return 'uncertain';}
  if(finished.has(k)){blocked.add(k);selected.delete(i);status.set(i,'سجل سبق تأكيده غير ظاهر الآن — راجع الفرع والحساب');return 'conflict';}
  blocked.delete(k);if(!validate(r,isAffiliated(r)))status.set(i,'غير مسجل — جاهز');return 'new';
}
async function preflight(){
  abort();log('فحص قائمة الطلاب المسجلين سابقاً؛ لن يتم الحفظ أثناء الفحص.');
  let rows=await openList(students[0]);abort();let totals={existing:0,conflict:0,uncertain:0,new:0};
  students.forEach((r,i)=>{if(!validate(r,true))totals[classify(i,rows)]++;});render();
  log(`اكتمل الفحص: موجود مسبقاً ${totals.existing} | غير مسجل ${totals.new} | تشابه أسماء ${totals.conflict} | حفظ غير مؤكد ${totals.uncertain}.`);
  return totals;
}
async function scanOnly(){if(busy||batch||!students.length)return;cancelled=false;running(true);render();try{await preflight();}catch(e){log('توقف الفحص: '+e.message);}finally{running(false);render();}}
$('scan').onclick=scanOnly;
async function setAffiliation(wanted){abort();let cb=checkbox();if(cb.checked!==wanted){if(!enabled(cb))throw Error('زر الانتساب غير متاح');cb.click();await delay(1000);}await waitFor(()=>checkbox().checked===wanted,7000);}
async function prepare(r){
  let ex=expected(r),rows=await openList(r);abort();
  if(sameName(r,rows).length)return {ready:false,rows};
  for(let i=0;i<6;i++)await fill(i,r[i]);
  for(const k of ['year','nation','eligible','religion','lang','vision','fail'])await choose(k,ex[k]);
  abort();let wanted=isAffiliated(r);await setAffiliation(false);if(section(r[8]))await choose('section',r[8]);if(wanted)await setAffiliation(true);
  await waitFor(()=>{let e=selectFor('section');return checkbox().checked===wanted&&section(e.selectedOptions[0]?.textContent)===section(ex.section);},10000).catch(()=>{throw Error('لم تثبت الشعبة النهائية «'+ex.section+'» أو حالة الانتساب المطلوبة؛ لم يتم الحفظ.');});
  verifyForm(r);return {ready:true,rows};
}
function batchProgress(){if(batch)tick(batch.ids.filter(i=>!selected.has(i)).length,batch.ids.length);}
async function run(){
  if(busy||(!batch&&!selected.size))return;
  if(!batch){let ids=[...selected].sort((a,b)=>a-b),n=stage(students[ids[0]][7]),aff=ids.filter(i=>isAffiliated(students[i])).length;
    if(!await ask(`سيُفحص جميع طلاب الصف أولاً ثم تُضاف السجلات غير الموجودة من بين ${ids.length} طالباً (${n===3?'الثالث متوسط':'السادس إعدادي'}). منتسب: ${aff} (شعبة ض)، غير منتسب: ${ids.length-aff} (شعبة EMIS). تحقق من المدرسة ومن انطباق القيم الثابتة على كل طالب: ذكر، العراق، مسلم، اللغة الفرنسية، سليم، لا يوجد رسوب، يحق له الاشتراك. الفرع: ${n===3?"متوسط":"علمي"}. هل تريد المتابعة؟`))return;
    batch={ids};
  }else if(!await ask('استئناف الدفعة في الحساب والمدرسة نفسيهما؟ سيُعاد فحص المسجلين قبل أي حفظ.'))return;
  cancelled=false;running(true);render();batchProgress();let active=-1,saveClicked=false;
  try{
    await preflight();batchProgress();abort();
    for(const i of batch.ids){
      abort();if(!selected.has(i))continue;active=i;saveClicked=false;let r=students[i],k=key(r);
      if(!eligible(i)){selected.delete(i);batchProgress();continue;}
      status.set(i,'جارٍ التعبئة');render();log(`جارٍ إضافة: ${full(r)} — متبقٍ ${selected.size}`);
      let {ready,rows}=await prepare(r);abort();if(totalCount()!==rows.length)throw Error('تغير العدد الكلي قبل الحفظ؛ أعد الاستئناف');
      if(!ready||sameName(r,rows).length){let result=classify(i,rows);if(result==='new')throw Error('تغيرت القائمة أثناء الفحص؛ أعد الاستئناف');batchProgress();render();continue;}
      verifyForm(r);let save=buttonFor('حفظ البيانات');if(!enabled(save))throw Error('زر الحفظ غير متاح');abort();
      saveClicked=true;save.click();
      await waitFor(()=>totalCount()===rows.length+1,22000);
      let actual=matches(r,await collectList(false,false));
      if(actual.length!==1||section(actual[0].section)!==section(notebookSection(r)))throw Error('ظهر سجل بعد الحفظ لكن الشعبة أو عدد السجلات غير مطابق. راجع الموقع.');
      saveClicked=false;finished.add(k);status.set(i,'حُفظ — شعبة '+notebookSection(r));selected.delete(i);batchProgress();render();await delay(500);
    }
    let count=batch.ids.length,saved=batch.ids.filter(i=>status.get(i)?.startsWith('حُفظ')).length,existing=batch.ids.filter(i=>finished.has(key(students[i]))&&!status.get(i)?.startsWith('حُفظ')).length;
    batchProgress();batch=null;log(`انتهت الدفعة: ${count} | حُفظ ${saved} | موجود مسبقاً ${existing} | للمراجعة أو غير مؤكد ${count-saved-existing}.`);
  }catch(e){
    if(active>=0){let k=key(students[active]);if(saveClicked){uncertain.add(k);selected.delete(active);status.set(active,'نتيجة حفظ غير مؤكدة — راجع الموقع');}else if(selected.has(active)&&!finished.has(k))status.set(active,'متوقف قبل الحفظ — سيُستأنف');}
    batchProgress();log(`${cancelled?'إيقاف مؤقت':'توقف'}: ${e.message} | متبقٍ ${selected.size}. اضغط استئناف الإضافة لإعادة الفحص ومتابعة الدفعة.${saveClicked?' الحفظ غير المؤكد لن يُعاد تلقائياً.':''}`);
  }finally{running(false);render();}
}
window.emisNotebookImport = rows => {
  if (busy || batch) return 'busy';
  const seen = new Set();
  for (const row of rows) {
    if (seen.has(key(row))) return 'duplicate';
    seen.add(key(row));
  }
  selected.clear();
  affiliated.clear();
  blocked.clear();
  status.clear();
  students = rows.sort((a,b)=>cmp.compare(a[8],b[8])||cmp.compare(full(a),full(b)));
  students.forEach((row,i)=>{
    if (finished.has(key(row))) status.set(i,'مسجل في هذه الجلسة');
    if (uncertain.has(key(row))) status.set(i,'حفظ غير مؤكد — راجع الموقع');
  });
  tick(0,1);
  log(`تم جلب ${students.length} طالباً من EMIS. سجلات تحتاج مراجعة: ${students.filter(r=>validate(r)).length}. حدد الطلاب المطلوبين.`);
  render();
  return 'ok';
};
$('run').onclick=run;render();
})();
