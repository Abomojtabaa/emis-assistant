// Pure, fail-closed rules shared by all notebook batches.
function createNotebookEngine(normalize) {
  const collator=new Intl.Collator('ar',{usage:'sort',sensitivity:'base',numeric:false});
  const compare=(a,b)=>collator.compare(normalize(a),normalize(b));
  // Birth year and section are individual student data, never batch presets.
  const presetFields=Object.freeze(['sex','branch','nation','eligible','religion','lang','vision','fail']);
  const presetRules=source=>Object.fromEntries(presetFields.flatMap(k=>{
    const rule=source?.[k];
    return rule&&typeof rule.label==='string'&&rule.label.length<=160
      ? [[k,{label:rule.label.trim(),fixed:rule.fixed===true}]] : [];
  }));
  // Do not route a source grade into a different official branch.
  const branchFamily=value=>{
    const n=normalize(value);
    if(/صناع/.test(n))return 'industrial';
    if(/زراع/.test(n))return 'agricultural';
    if(/تجار/.test(n))return 'commercial';
    if(/فنون/.test(n))return 'arts';
    if(/حاسوب/.test(n))return 'computing';
    if(/سياح|فندق/.test(n))return 'hospitality';
    if(/مهني|تطبيق/.test(n)&&!/علمي/.test(n))return 'vocational';
    if(/ابتدائ/.test(n))return 'primary';
    if(/متوسط/.test(n))return 'middle';
    if(/علمي/.test(n))return 'science';
    if(/ادبي|أدبي/.test(n))return 'literary';
    return '';
  };
  const branchCompatible=(grade,branch)=>{
    const f=branchFamily(grade);
    return !!f&&f===branchFamily(branch);
  };
  const genderFamily=value=>{
    const n=normalize(value);
    if(/^(ذكر|ذكور|بنين|طالب)$/.test(n))return 'male';
    if(/^(انثي|انثى|أنثى|اناث|إناث|بنات|طالبة|انثي)$/.test(n))return 'female';
    return '';
  };
  const scopedRows=(rows,grade)=>Array.isArray(rows)&&rows.length>0&&!!normalize(grade)&&rows.every(r=>Array.isArray(r)&&normalize(r[7])===normalize(grade));
  const optionScope=(scope,sex,branch)=>JSON.stringify([String(scope),normalize(sex),normalize(branch)]);
  // A space inside an original name field is not a field separator.
  // Never reconstruct the four official fields by splitting the display name.
  const validParts=p=>Array.isArray(p)&&p.length===4&&p.every(x=>typeof x==='string'&&normalize(x).length>0);
  const compareParts=(a,b)=>{
    if(!validParts(a)||!validParts(b))throw Error('Unverified name components');
    for(let i=0;i<4;i++){const c=compare(a[i],b[i]);if(c)return c;}
    return 0;
  };
  const compareRecords=(a,b,strict=false)=>{
    if(validParts(a.parts)&&validParts(b.parts))return compareParts(a.parts,b.parts);
    if(strict)throw Error('Unverified name components');
    return compare(a.name,b.name);
  };
  const orderIssues=(rows,strict=false)=>{
    const unknown=rows.flatMap((r,i)=>strict&&!validParts(r.parts)?[{position:i+1,name:r.name}]:[]);
    const inversions=[];
    for(let i=1;i<rows.length;i++){
      const a=rows[i-1],b=rows[i];
      if(strict&&(!validParts(a.parts)||!validParts(b.parts)))continue;
      if(compareRecords(a,b,strict)>0)inversions.push({before:i,after:i+1,first:a.name,second:b.name});
    }
    return {unknown,inversions};
  };
  const ordered=(rows,strict=false)=>{
    const issues=orderIssues(rows,strict);
    return !issues.unknown.length&&!issues.inversions.length;
  };
  const index=rows=>{
    const byName=new Map();
    for(const row of rows){const name=normalize(row.name);if(!byName.has(name))byName.set(name,[]);byName.get(name).push(row);}
    return byName;
  };
  const priorIssue=(rows,target,isResolved)=>{
    for(let i=0;i<target;i++)if(!isResolved(i))return i;
    return -1;
  };
  const describeOrder=(rows,strict=false)=>{
    const {unknown,inversions}=orderIssues(rows,strict);
    if(unknown.length){const x=unknown[0];return 'تعذر إثبات حقول الاسم للسجل '+x.position+': '+x.name+'؛ يلزم التحقق من مطابقته مع EMIS';}
    if(inversions.length){const x=inversions[0];return 'خلل التسلسل بين الموضعين '+x.before+' و'+x.after+': '+x.first+' ثم '+x.second;}
    return '';
  };
  const appendIssue=(rows,target,strict=false)=>{
    const record=typeof target==='string'?{name:target}:target;
    const issue=describeOrder(rows,strict);if(issue)return issue;
    if(strict&&!validParts(record.parts))return 'حقول الاسم الرباعي غير مكتملة';
    const later=rows.findIndex(row=>compareRecords(row,record,strict)>0);
    if(later>=0)return 'لا يجوز إلحاق '+record.name+'؛ يسبقه في القائمة اسم لاحق أبجدياً في الموضع '+(later+1)+': '+rows[later].name;
    return '';
  };
  const same=(a,b)=>normalize(a.name)===normalize(b.name)&&normalize(a.mother)===normalize(b.mother)&&String(a.year)===String(b.year)&&normalize(a.section)===normalize(b.section);
  const appendConfirmed=(before,after,row)=>after.length===before.length+1&&before.every((x,i)=>same(x,after[i]))&&same(after[after.length-1],row);
  // The server automatically sorts the roster. Verify its contents, not
  // positions. Preserve multiplicities and all visible record fields,
  // including a known exam number. Name normalization is for matching only,
  // not for proving that existing records have remained unchanged.
  const cell=v=>String(v??'').normalize('NFC').replace(/\s+/g,' ').trim();
  const recordKey=r=>JSON.stringify([r.name,r.mother,r.year,r.section,r.exam].map(cell));
  const insertionConfirmed=(before,after,row)=>{
    if(after.length!==before.length+1||!cell(row.name))return false;
    const targetName=normalize(row.name);
    if(before.some(r=>normalize(r.name)===targetName))return false;
    const hits=after.filter(r=>normalize(r.name)===targetName);
    if(hits.length!==1||recordKey(hits[0])!==recordKey(row))return false;
    const expected=new Map();
    for(const r of [...before,row]){
      const k=recordKey(r);expected.set(k,(expected.get(k)||0)+1);
    }
    for(const r of after){
      const k=recordKey(r),n=expected.get(k)||0;
      if(!n)return false;
      if(n===1)expected.delete(k);else expected.set(k,n-1);
    }
    return expected.size===0;
  };
  // Only an incomplete record that was never confirmed or sent can be
  // deferred. Ambiguous saves and mismatched identities remain blocking.
  const canDefer=(kind,problem,uncertain,finished)=>kind==='incomplete'&&!!problem&&!uncertain&&!finished;
  // An empty/missing exam cell is not zero. The check is necessary,
  // but never sufficient to authorize changing a student's identity.
  const examGate=rows=>{
    let zero=0,assigned=0,unknown=0;
    for(const r of rows){
      const value=String(r.exam??'').trim().replace(/[٠-٩]/g,c=>String(c.charCodeAt(0)-1632)).replace(/[۰-۹]/g,c=>String(c.charCodeAt(0)-1776));
      if(/^0+$/.test(value))zero++;
      else if(/^\d+$/.test(value))assigned++;
      else unknown++;
    }
    return {zero,assigned,unknown,total:rows.length,allZero:rows.length>0&&zero===rows.length};
  };
  // Read-only proposal: retain every actual record, flag ambiguous names,
  // and never describe a slot as a student ID or issue a write.
  const planOrder=(rows,candidates,strict=false)=>{
    const byName=index(rows),wanted=index(candidates),review=[];
    const {unknown,inversions}=orderIssues(rows,strict);
    const items=rows.map((r,i)=>({name:r.name,mother:r.mother,year:r.year,section:r.section,exam:r.exam??'',parts:r.parts,from:i+1,kind:'existing'}));
    for(const x of unknown)review.push({name:x.name,reason:'تعذر إثبات حقول الاسم في الموضع '+x.position});

    for(const c of candidates){
      const hits=byName.get(normalize(c.name))||[];
      if((wanted.get(normalize(c.name))||[]).length!==1||hits.length>1){review.push({name:c.name,reason:'اسم متشابه أو مكرر'});continue;}
      if(hits.length===1){
        if(!same(hits[0],c))review.push({name:c.name,reason:'اختلاف في بيانات المطابقة'});
      }else{
        items.push({name:c.name,mother:c.mother,year:c.year,section:c.section,parts:c.parts,exam:'',from:null,kind:'missing'});
      }
    }
    const complete=!strict||items.every(x=>validParts(x.parts));
    if(complete)items.sort((x,y)=>compareRecords(x,y,strict)||(x.from??Number.MAX_SAFE_INTEGER)-(y.from??Number.MAX_SAFE_INTEGER));
    // No speculative positions when even one name cannot be resolved.
    const proposed=complete?items.map((x,i)=>({...x,to:i+1})):[];
    return {current:rows.map((r,i)=>({name:r.name,mother:r.mother,year:r.year,section:r.section,exam:r.exam??'',from:i+1})),proposed,inversions,review,complete,unknown,examGate:examGate(rows),
      missing:items.filter(x=>x.kind==='missing').length,moved:complete?proposed.filter(x=>x.from!==null&&x.from!==x.to).length:null};
  };
  return {presetFields,presetRules,branchFamily,branchCompatible,genderFamily,scopedRows,optionScope,compare,compareParts,validParts,compareRecords,orderIssues,describeOrder,ordered,index,priorIssue,appendIssue,appendConfirmed,insertionConfirmed,canDefer,examGate,planOrder};
}
