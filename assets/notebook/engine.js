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
  return {compare,ordered,index,priorIssue,appendIssue,appendConfirmed};
}
