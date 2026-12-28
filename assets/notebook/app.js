(()=>{'use strict';
const EMIS=location.hostname==='emis.moedu.gov.iq', NOTE=location.hostname==='edustd.ur.gov.iq';
if(!EMIS&&!NOTE)return;if(NOTE&&!/^\/studentssch\/?$/i.test(location.pathname))return;
const previous=document.getElementById('emis-bridge-host');
if(previous){previous.shadowRoot.getElementById('launch').click();return;}
const H=['اسم الطالب','اسم الأب','اسم الجد','اسم جد الأب','اسم الأم','اسم أب الأم','سنة التولد','الصف','الشعبة'];
const F=['name','fatherName','grandFatherName','fathersGrandFatherName','motherName','mothersFatherName'];
const S={sex:'SexId',branch:'AccId',year:'Birth',nation:'NationalityId',eligible:'CancelReasonId',religion:'ReligionId',lang:'StdLangId',vision:'BlindId',fail:'FailerId',section:'SectionId'};
const str=v=>String(v??'').trim(), digits=s=>str(s).replace(/[٠-٩]/g,c=>String(c.charCodeAt(0)-1632)).replace(/[۰-۹]/g,c=>String(c.charCodeAt(0)-1776));
const norm=s=>digits(s).normalize('NFKC').replace(/[\u0640\u064b-\u065f\u0670\u200e\u200f]/g,'').replace(/[أإآٱ]/g,'ا').replace(/ى/g,'ي').replace(/\s+/g,' ').trim();
const stage=s=>{let n=norm(s);return /^(الثالث|3)(\s|$)/.test(n)&&!n.includes('ابتدائي')&&(!n.includes('اعدادي'))?3:/^(السادس|6)(\s|$)/.test(n)&&!n.includes('ابتدائي')&&!n.includes('متوسط')?6:0;};
const section=s=>norm(s).replace(/^شعب[ةه]\s*/,'').replace(/^\s*[(:-]\s*|\s*[)]\s*$/g,'').replace(/ه‍/g,'ه').trim();
const isAffiliated=r=>affiliated.has(key(r));
const notebookSection=r=>isAffiliated(r)?'ض':r[8];
const year=s=>{let m=digits(s).match(/^([12]\d{3})(?:$|[-/T])/);return m?m[1]:'';};
const cmp=new Intl.Collator('ar',{sensitivity:'base',numeric:true});
const full=r=>r.slice(0,4).join(' '), mother=r=>r.slice(4,6).join(' '), key=r=>[norm(full(r)),norm(mother(r)),r[6],stage(r[7])].join('|');
const delay=ms=>new Promise(r=>setTimeout(r,ms));
let cancelled=false,busy=false,students=[],selected=new Set(),finished=new Set(),uncertain=new Set(),affiliated=new Set(),blocked=new Set(),batch=null;
function validate(r,allowMissingSection=false){if(r.length<9||r.slice(0,6).some(v=>!str(v)))return 'اسم ناقص';if(!/^\d{4}$/.test(r[6]))return 'سنة تولد غير صالحة';if(!stage(r[7]))return 'صف غير مدعوم';if(!allowMissingSection&&!section(r[8]))return 'شعبة مفقودة';return '';}
const host=document.createElement('div');host.id='emis-bridge-host';host.style.cssText='position:fixed;z-index:2147483647;bottom:18px;left:18px;direction:rtl;';document.documentElement.append(host);const root=host.attachShadow({mode:'open'});
root.innerHTML=`<style>:host{font-family:Arial,sans-serif;color:#183744}*{box-sizing:border-box}button,input{font:inherit}button{border:0;border-radius:8px;padding:10px 14px;background:#176c69;color:white;cursor:pointer;font-weight:bold}button:disabled{opacity:.45;cursor:not-allowed}button.secondary{background:#e8eff1;color:#173b4b}button.stop{background:#a63e35}#panel{background:#fff;border:1px solid #b8cbd0;border-radius:14px;box-shadow:0 10px 40px #0003;width:min(760px,calc(100vw - 36px));max-height:86vh;overflow:auto;padding:16px;font-size:14px}#panel[hidden]{display:none}header{display:flex;justify-content:space-between;align-items:center;gap:8px}h2{margin:0;font-size:19px}p{line-height:1.6;margin:10px 0}.bar{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin:10px 0}.log{white-space:pre-wrap;overflow-wrap:anywhere;background:#f2f6f7;border-radius:8px;padding:10px;max-height:125px;overflow:auto;line-height:1.6}.table{max-height:270px;overflow:auto;border:1px solid #dbe5e7;border-radius:7px}table{border-collapse:collapse;width:100%;font-size:13px}td,th{padding:7px;border-bottom:1px solid #e5ecee;text-align:right}th{background:#e7f0f1;position:sticky;top:0}input[type=search]{padding:8px;border:1px solid #bacbd0;border-radius:7px}input[type=number]{padding:8px;width:110px}#launch{box-shadow:0 3px 12px #0003}progress{width:100%;height:12px}small{color:#526a72}.warn{color:#9c322b;font-weight:bold}</style><button id="launch">${EMIS?'تصدير طلاب EMIS':'استيراد طلاب Excel'}</button><section id="panel" hidden><header><h2>${EMIS?'جسر EMIS | تصدير الطلاب — 1.4.0':'جسر الدفتر الإلكتروني | تسجيل الطلاب'}</h2><button id="hide" class="secondary">طي</button></header><p>تعمل الإضافة محلياً ضمن جلسة حسابك. لا تُرسل الملفات إلى خدمات خارجية.</p>${EMIS?`<div class="bar"><label>معرف المدرسة <input id="school" type="number" min="1"></label><button id="export">استيراد الثالث والسادس وتصدير Excel</button></div><small>يفحص الصفوف والشعب من تفاصيل الطلاب، ولا يعدّل أي سجل في EMIS.</small>`:`<div class="bar"><span>اختر ملف Excel من الشريط العلوي</span><input id="file" type="file" hidden><input id="search" type="search" placeholder="البحث بالاسم أو الشعبة"></div><p id="info">اختر ملفاً واحداً للثالث أو السادس.</p><div class="bar"><button id="all" class="secondary">تحديد الكل</button><button id="none" class="secondary">إلغاء التحديد</button><button id="affAll" class="secondary">الكل انتساب</button><button id="affNone" class="secondary">الكل غير منتسب</button><button id="scan" class="secondary" disabled>فحص المسجلين سابقاً</button><button id="run" disabled>إضافة الطلاب المختارين</button><button id="resetBatch" class="secondary" hidden>إنهاء الدفعة الحالية</button></div><div class="table"><table><thead><tr><th>اختيار</th><th>اسم الطالب</th><th>التولد</th><th>شعبة EMIS</th><th>انتساب</th><th>شعبة الدفتر</th><th>الحالة</th></tr></thead><tbody id="rows"></tbody></table></div><p class="warn">الانتساب اختياري للصفين. المنتسب: الشعبة النهائية «ض». غير المنتسب: شعبة Excel الأصلية. افتراضياً جميع الطلاب غير منتسبين؛ حدد الانتساب قبل البدء. عند غياب الشعبة يمكن تسجيل الطالب منتسباً فقط؛ اختر الانتساب ثم تحديد الكل.</p>`}<div class="bar"><button id="stop" class="stop" disabled>إيقاف مؤقت</button></div><progress id="progress" value="0" max="1"></progress><div id="log" class="log" role="status">جاهز.</div></section>`;
const $=id=>root.getElementById(id), log=t=>{$('log').textContent=t;}, tick=(n,m)=>{$('progress').max=Math.max(1,m);$('progress').value=n;};
$('launch').onclick=()=>{$('panel').hidden=false;$('launch').hidden=true;};$('hide').onclick=()=>{$('panel').hidden=true;$('launch').hidden=false;};$('stop').onclick=()=>{cancelled=true;log('طُلب الإيقاف. إن أُرسل الحفظ ننتظر التحقق منه، وإلا نتوقف قبل الحفظ.');$('stop').disabled=true;};
$('launch').click();
window.emisNotebookBusy=()=>busy || !!batch;
function running(v){busy=v;$('stop').disabled=!v;for(const id of ['export','school','file','all','none','search','affAll','affNone','scan','resetBatch'])if($(id))$(id).disabled=v;if($('run'))$('run').disabled=v||!selected.size;if(!v&&NOTE)render();}
function abort(){if(cancelled){let e=Error('تم الإيقاف بطلب المستخدم');e.paused=true;throw e;}}
// Native save dialogs are opened only by the toolbar action.
const exports = window.emisNotebookFiles = [];
async function saveFile(blob,name){
  const data = await new Promise((resolve,reject)=>{
    const reader=new FileReader();
    reader.onerror=()=>reject(Error('تعذر تجهيز الملف'));
    reader.onload=()=>resolve(reader.result.split(',')[1]);
    reader.readAsDataURL(blob);
  });
  exports.push({name,data});
}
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
// EMIS runs in the site's MAIN world. Do not read, copy or store session tokens.
function siteClient(){
  const roots=[document.querySelector('#q-app'),document.querySelector('#app'),...document.querySelectorAll('[data-v-app]')].filter(Boolean);
  for(const el of new Set(roots)){
    const props=el.__vue_app__?.config?.globalProperties;
    for(const k of ['$api','$axios']){
      const c=props?.[k];if(!c||typeof c.get!=='function'||!c.defaults||!c.interceptors)continue;
      try{if(c.defaults.baseURL&&new URL(c.defaults.baseURL,location.origin).origin!==location.origin)continue;}catch{continue;}
      return c;
    }
  }
  return null;
}
function pageXHR(u){return new Promise((resolve,reject)=>{
  const x=new XMLHttpRequest();x.open('GET',u.href,true);x.withCredentials=true;x.timeout=25000;
  x.setRequestHeader('Accept','application/json, text/plain, */*');
  x.onload=()=>{if(x.status<200||x.status>=300)return reject({status:x.status});
    if(!/json/i.test(x.getResponseHeader('Content-Type')||''))return reject({kind:'json'});
    try{resolve(JSON.parse(x.responseText));}catch{reject({kind:'json'});}};
  x.onerror=()=>reject({kind:'network'});x.ontimeout=()=>reject({kind:'timeout'});x.onabort=()=>reject({kind:'network'});x.send();
});}
async function api(path,query={}){
  abort();const u=new URL(path,location.origin);
  if(u.origin!==location.origin||!/^\/api\/(?:student\/(?:getstudents|getstudent\/\d+)|selectoption\/getAvailableStagesForStudent)$/.test(u.pathname))throw Error('مسار غير مسموح');
  for(const [k,v] of Object.entries(query))u.searchParams.set(k,String(v));
  const client=siteClient(),method=client?'Axios الموقع':'XHR داخل الموقع';
  const task=path.includes('getAvailableStages')?'استيراد الصفوف':path.endsWith('getstudents')?'قائمة الطلاب':'تفاصيل الطالب';
  try{
    let data;
    if(client){const r=await client.get(u.href,{withCredentials:true,timeout:25000,headers:{Accept:'application/json, text/plain, */*'}});data=r?.data;if(typeof r?.status!=='number'||r.status<200||r.status>=300)throw {status:r?.status,kind:'json'};}
    else data=await pageXHR(u);
    if(!data||typeof data!=='object')throw {kind:'json'};
    return data;
  }catch(e){const status=e?.response?.status||e?.status;
    const prefix=task+' | '+method+' | '+path.replace(/getstudent\/\d+$/,'getstudent/{id}')+' — ';
    if(status===401)throw Error(prefix+'HTTP 401: لم يقبل الخادم الجلسة. حدّث صفحة الطلاب، وتأكد من أن الموقع نفسه يعرض القائمة، ثم أعد المحاولة.');
    if(status===403)throw Error(prefix+'HTTP 403: لا توجد صلاحية لهذا الطلب؛ تحقق من صلاحيات الحساب.');
    if(status)throw Error(prefix+'HTTP '+status);
    if(e?.kind==='json')throw Error(prefix+'لم تصل استجابة JSON متوقعة.');
    throw Error(prefix+(e?.kind==='timeout'||e?.code==='ECONNABORTED'?'انتهت مهلة الاتصال.':'تعذر الاتصال بالموقع.'));
  }
}
async function listStage(school,n){let name=n===3?'الثالث':'السادس',out=[],seen=new Set(),total=null;for(let p=1;p<=500;p++){let x=await api('/api/student/getstudents',{page:p,rowsPerPage:20,sortBy:'id',sortOrder:'desc','columnFilter[studentStage]':name,entityId:school});if(!Array.isArray(x.data)||!Number.isInteger(Number(x.meta?.totalCount)))throw Error('بنية قائمة EMIS غير متوقعة');let t=Number(x.meta.totalCount);if(total===null)total=t;else if(t!==total)throw Error('تغير عدد السجلات أثناء الفحص؛ أعد التصدير');for(const r of x.data){if(r.id==null||seen.has(String(r.id)))throw Error('معرف مفقود أو متكرر أثناء التصفح');seen.add(String(r.id));if(String(r.schoolId)!==String(school)||stage(r.studentStage)!==n)throw Error('النتائج لا تطابق المدرسة والصف المحددين');out.push(r);}log(`الصف ${name}: قائمة ${out.length} من ${total}`);if(out.length===total)return out;if(!x.data.length||out.length>total)throw Error('قائمة غير مكتملة');}throw Error('تجاوز حد الصفحات');}
async function exportAll(){if(busy)return;exports.length=0;const school=digits($('school').value);if(!/^\d+$/.test(school)||!Number(school)){log('حدد معرف المدرسة من رابط صفحة الطلاب.');return;}cancelled=false;running(true);tick(0,1);try{let stages=await api('/api/selectoption/getAvailableStagesForStudent',{schoolId:school});if(!Array.isArray(stages)||![3,6].every(n=>stages.some(s=>stage(s.displayName)===n)))throw Error('لم يثبت وجود الثالث والسادس في المدرسة المحددة');let groups=[];for(const n of [3,6])groups.push({n,list:await listStage(school,n),rows:[]});let total=groups.reduce((a,g)=>a+g.list.length,0),done=0,problems=0;for(const g of groups){for(const row of g.list){abort();let d=await api('/api/student/getstudent/'+encodeURIComponent(row.id));if(String(d.id)!==String(row.id)||String(d.schoolId)!==String(school)||stage(d.stageName)!==g.n||!stages.some(s=>String(s.value)===String(d.stageId)&&stage(s.displayName)===g.n))throw Error('تفاصيل الطالب لا تطابق الصف والمدرسة؛ توقف التصدير');let r=[...F.map(k=>str(d[k])),year(d.dateOfBirth),str(d.stageName),str(d.classRoomName)];if(validate(r))problems++;g.rows.push(r);tick(++done,total);log(`استيراد التفاصيل ${done} / ${total} — سجلات تحتاج مراجعة: ${problems}`);await delay(70);}}abort();for(const g of groups){let map=new Map();for(const r of g.rows){let k=r[8]||'بلا شعبة';if(!map.has(k))map.set(k,[]);map.get(k).push(r);}if(!map.size)map.set('لا توجد سجلات',[]);let used=new Set(),sheets=[...map.entries()].sort((a,b)=>cmp.compare(a[0],b[0])).map(([k,rs])=>{let name=('شعبة '+k).replace(/[\\/?*\[\]:]/g,'-').slice(0,31),base=name,i=1;while(used.has(name.toLowerCase()))name=base.slice(0,26)+' '+(++i);used.add(name.toLowerCase());return{name,rows:[H,...rs.sort((a,b)=>cmp.compare(full(a),full(b))||cmp.compare(mother(a),mother(b)))]};});await saveFile(LocalXlsx.write(sheets),`طلاب_${g.n===3?'الثالث':'السادس'}_${school}.xlsx`);await delay(350);}log(`اكتمل التصدير: الثالث ${groups[0].rows.length}، السادس ${groups[1].rows.length}. سجلات ناقصة: ${problems}. اضغط حفظ الملفات في الشريط العلوي قبل مغادرة الصفحة.`);}catch(e){log('توقف التصدير: '+e.message);}finally{running(false);}}
if(EMIS){let m=location.pathname.match(/\/schools\/(\d+)/);$('school').value=m?.[1]||'';$('export').onclick=exportAll;return;}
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
  for(const id of ['file','all','none','affAll','affNone'])$(id).disabled=locked;
  $('scan').disabled=locked||!students.length;
  $('resetBatch').hidden=!batch;$('resetBatch').disabled=busy;
  $('run').disabled=busy||(!batch&&!selected.size);$('run').textContent=batch?'استئناف الإضافة':'إضافة الطلاب المختارين';
  $('info').textContent=students.length?`الصف: ${stage(students[0][7])===3?'الثالث متوسط':'السادس إعدادي'} | العدد: ${students.length} | المحدد: ${selected.size} | المنتسبون المحددون: ${[...selected].filter(i=>isAffiliated(students[i])).length} | المسجلون: ${students.filter(r=>finished.has(key(r))).length} | للمراجعة: ${students.filter(r=>blocked.has(key(r))||uncertain.has(key(r))).length}`:'اختر ملفاً واحداً للثالث أو السادس.';
}
$('search').oninput=render;
$('all').onclick=()=>{if(busy||batch)return;students.forEach((r,i)=>{if(eligible(i))selected.add(i);});render();};
$('none').onclick=()=>{if(busy||batch)return;selected.clear();render();};
function bulkAffiliation(v){if(busy||batch)return;students.forEach((r,i)=>{if(canAff(i))setRowAff(i,v);});render();}
$('affAll').onclick=()=>bulkAffiliation(true);$('affNone').onclick=()=>bulkAffiliation(false);
$('resetBatch').onclick=async()=>{if(busy||!batch)return;if(!await ask('إنهاء الدفعة الحالية؟ السجلات المحفوظة تبقى في الدفتر ولن تُحذف.'))return;batch=null;tick(0,1);log('أُنهِيَت الدفعة. يمكن تعديل الاختيار والانتساب ثم بدء دفعة جديدة.');render();};
window.emisNotebookImport=async f=>{if(busy||batch)return;if(!f)return;selected.clear();students=[];status.clear();affiliated.clear();blocked.clear();finished.clear();render();running(true);try{const sheets=await LocalXlsx.read(f),out=[];for(const sh of sheets){let rows=sh.rows.filter(r=>r.some(v=>str(v)));if(!rows.length)continue;let header=rows.shift().map(norm),indexes=H.map(h=>header.indexOf(norm(h)));if(indexes.some(i=>i<0))throw Error('عناوين الأعمدة لا تطابق ملف التصدير: '+sh.name);for(const raw of rows){let r=indexes.map(i=>str(raw[i]));r[6]=digits(r[6]);out.push(r);}}if(!out.length)throw Error('لا توجد سجلات طلاب');let kinds=new Set(out.map(r=>stage(r[7])));if(kinds.size!==1||kinds.has(0))throw Error('الملف مختلط أو يحتوي صفاً غير معروف. ارفع ملفاً خاصاً بالثالث أو السادس فقط.');let seen=new Set();for(const r of out){if(seen.has(key(r)))throw Error('الملف يتضمن سجلاً مكرراً أو طالبين لا يمكن تمييزهما بالحقول المتاحة. راجع الملف.');seen.add(key(r));}students=out.sort((a,b)=>cmp.compare(a[8],b[8])||cmp.compare(full(a),full(b)));for(let i=0;i<students.length;i++){let k=key(students[i]);if(finished.has(k))status.set(i,'مسجل في هذه الجلسة');if(uncertain.has(k))status.set(i,'حفظ غير مؤكد — راجع الموقع');}log(`تمت قراءة ${students.length} طالباً من ${sheets.length} شيت. سجلات تحتاج مراجعة: ${students.filter(validate).length}. حدد الطلاب المطلوبين.`);}catch(e){log('لم يُستورد الملف: '+e.message);}finally{running(false);render();}};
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
    if(!await ask(`سيُفحص جميع طلاب الملف أولاً ثم تُضاف السجلات غير الموجودة من بين ${ids.length} طالباً (${n===3?'الثالث متوسط':'السادس إعدادي'}). منتسب: ${aff} (شعبة ض)، غير منتسب: ${ids.length-aff} (شعبة Excel). تأكد من المدرسة والقيم الثابتة. هل تريد المتابعة؟`))return;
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
$('run').onclick=run;render();
})();
