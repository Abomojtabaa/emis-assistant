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
  // The operator selects the official destination independently of the
  // EMIS source grade. No inference from Arabic grade or branch labels.
  // Require the selected label to identify exactly one live option.
  const exactBranch=(chosen,options)=>{
    if(typeof chosen!=='string'||!normalize(chosen)||!Array.isArray(options))return '';
    const hits=options.filter(v=>typeof v==='string'&&normalize(v)===normalize(chosen));
    return hits.length===1?hits[0]:'';
  };
  // End only the local batch. Retain the minimal identity journal needed
  // to reconcile previous writes, including an in-flight save and its room.
  const endCheckpoint=source=>{
    const ids=v=>Array.isArray(v)?v.filter(x=>typeof x==='string'&&/^\d{1,24}$/.test(x)):[];
    const confirmed=[...new Set(ids(source.confirmed))];
    const uncertain=[...new Set([...ids(source.uncertain),...ids([source.inFlight])])];
    const keep=new Set([...confirmed,...uncertain]);
    return {v:1,scope:source.scope,config:{},plan:[],aff:ids(source.aff).filter(id=>keep.has(id)),confirmed,uncertain,inFlight:''};
  };
  const genderFamily=value=>{
    const n=normalize(value);
    if(/^(ذكر|ذكور|بنين|طالب)$/.test(n))return 'male';
    if(/^(انثي|انثى|أنثى|اناث|إناث|بنات|طالبة|انثي)$/.test(n))return 'female';
    return '';
  };
  // A mixed roster must use the gender of each individual student.
  const mixedRoster=(rows,school)=>/مختلط/.test(normalize(school))||new Set(rows.map(r=>genderFamily(r[9])).filter(Boolean)).size>1;
  const rosterGender=(rows,school)=>{
    const known=[...new Set(rows.map(r=>genderFamily(r[9])).filter(Boolean))];
    if(mixedRoster(rows,school))return '';
    const named=/للبنين|للذكور/.test(normalize(school))?'male':/للبنات|للاناث/.test(normalize(school))?'female':'';
    return known.length===1?known[0]:named;
  };
  const genderRule=(rules, mixed)=>{
    const clean=presetRules(rules);
    if(mixed&&clean.sex)clean.sex.fixed=false;
    return clean;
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
  const index=rows=>{
    const byName=new Map();
    for(const row of rows){const name=normalize(row.name);if(!byName.has(name))byName.set(name,[]);byName.get(name).push(row);}
    return byName;
  };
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
  const exactText=cell;
  const exactParts=(a,b)=>validParts(a)&&validParts(b)&&a.every((v,i)=>exactText(v)===exactText(b[i]));
  const uniqueName=(name,hits,sourceNames)=>Array.isArray(hits)&&hits.length===1&&!!exactText(name)&&exactText(hits[0].name)===exactText(name)&&sourceNames.filter(v=>normalize(v)===normalize(name)).length===1;
  // An edit replaces exactly one already-existing row. No changes to the
  // exam number, other rows or total roster size are allowed.
  const replacementConfirmed=(before,after,old,row)=>{
    if(before.length!==after.length||!exactText(old.name)||exactText(old.name)!==exactText(row.name)||exactText(old.exam)!==exactText(row.exam))return false;
    const oldKey=recordKey(old),newKey=recordKey(row),name=normalize(old.name);
    const original=before.filter(r=>normalize(r.name)===name),actual=after.filter(r=>normalize(r.name)===name);
    if(original.length!==1||actual.length!==1||recordKey(original[0])!==oldKey||recordKey(actual[0])!==newKey)return false;
    const expected=new Map();
    for(const r of before){
      const k=recordKey(r)===oldKey?newKey:recordKey(r);
      expected.set(k,(expected.get(k)||0)+1);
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
  return {presetFields,presetRules,endCheckpoint,exactBranch,genderFamily,mixedRoster,rosterGender,genderRule,scopedRows,optionScope,compare,compareParts,validParts,index,insertionConfirmed,exactText,exactParts,uniqueName,replacementConfirmed,canDefer};
}
