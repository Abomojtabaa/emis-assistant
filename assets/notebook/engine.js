// Pure, fail-closed rules shared by all notebook batches.
function createNotebookEngine(normalize) {
  const collator=new Intl.Collator('ar',{usage:'sort',sensitivity:'base',numeric:false});
  const compare=(a,b)=>collator.compare(normalize(a),normalize(b));
  const ordered=rows=>rows.every((row,i)=>i===0||compare(rows[i-1].name,row.name)<=0);
  const index=rows=>{
    const byName=new Map();
    for(const row of rows){const name=normalize(row.name);if(!byName.has(name))byName.set(name,[]);byName.get(name).push(row);}
    return byName;
  };
  const priorIssue=(rows,target,isResolved)=>{
    for(let i=0;i<target;i++)if(!isResolved(i))return i;
    return -1;
  };
  const appendIssue=(rows,name)=>{
    if(!ordered(rows))return 'القائمة المعروضة غير مرتبة أبجدياً؛ راجع الدفتر قبل الإضافة';
    if(rows.some(row=>compare(row.name,name)>0))return 'يوجد اسم لاحق أبجدياً في الدفتر؛ لا يجوز إلحاق هذا الطالب بنهاية القائمة';
    return '';
  };
  const same=(a,b)=>normalize(a.name)===normalize(b.name)&&normalize(a.mother)===normalize(b.mother)&&String(a.year)===String(b.year)&&normalize(a.section)===normalize(b.section);
  const appendConfirmed=(before,after,row)=>after.length===before.length+1&&before.every((x,i)=>same(x,after[i]))&&same(after[after.length-1],row);
  // Read-only proposal: retain every actual record, flag ambiguous names,
  // and never describe a slot as a student ID or issue a write.
  const planOrder=(rows,candidates)=>{
    const byName=index(rows),wanted=index(candidates),review=[],inversions=[];
    const items=rows.map((r,i)=>({name:r.name,mother:r.mother,year:r.year,section:r.section,from:i+1,kind:'existing'}));
    for(let i=1;i<rows.length;i++)if(compare(rows[i-1].name,rows[i].name)>0)inversions.push({before:i,after:i+1,first:rows[i-1].name,second:rows[i].name});
    for(const c of candidates){
      const hits=byName.get(normalize(c.name))||[];
      if((wanted.get(normalize(c.name))||[]).length!==1||hits.length>1){review.push({name:c.name,reason:'اسم متشابه أو مكرر'});continue;}
      if(hits.length===1){
        if(!same(hits[0],c))review.push({name:c.name,reason:'اختلاف في بيانات المطابقة'});
      }else{
        items.push({name:c.name,mother:c.mother,year:c.year,section:c.section,from:null,kind:'missing'});
      }
    }
    items.sort((x,y)=>compare(x.name,y.name)||(x.from??Number.MAX_SAFE_INTEGER)-(y.from??Number.MAX_SAFE_INTEGER));
    const proposed=items.map((x,i)=>({...x,to:i+1}));
    return {current:rows.map((r,i)=>({name:r.name,section:r.section,from:i+1})),proposed,inversions,review,
      missing:proposed.filter(x=>x.kind==='missing').length,moved:proposed.filter(x=>x.from!==null&&x.from!==x.to).length};
  };
  return {compare,ordered,index,priorIssue,appendIssue,appendConfirmed,planOrder};
}
