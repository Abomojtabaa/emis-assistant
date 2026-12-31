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
    // EMIS can name the terminal secondary grade without a track.
    if(/اعدادي|إعدادي|أعدادي|اعدادية|إعدادية/.test(n))return 'preparatory';
    return '';
  };
  const gradeNumber=value=>{
    const n=normalize(value).replace(/^(الصف|المرحلة|المرحله|صف|مرحله)\s+/,'');
    if(/^(الاول|الأول|الاولى|الاولي|اول|أول|1|١|۱)(\s|$)/.test(n))return 1;
    if(/^(الثاني|الثانية|الثانيه|ثاني|2|٢|۲)(\s|$)/.test(n))return 2;
    if(/^(الرابع|الرابعة|الرابعه|رابع|4|٤|۴)(\s|$)/.test(n))return 4;
    if(/^(الثالث|الثالثة|الثالثه|ثالث|ثالثة|3|٣|۳)(\s|$)/.test(n))return 3;
    if(/^(الخامس|الخامسة|الخامسه|خامس|خامسة|5|٥|۵)(\s|$)/.test(n))return 5;
    if(/^(السادس|السادسة|السادسه|سادس|سادسة|6|٦|۶)(\s|$)/.test(n))return 6;
    return 0;
  };
  const terminalGrade=grade=>{
    const family=branchFamily(grade),n=gradeNumber(grade);
    if(['primary','science','literary','preparatory'].includes(family))return n===6;
    if(family==='middle')return n===3;
    if(family==='arts')return n===3||n===5;
    return ['industrial','agricultural','commercial','computing','hospitality','vocational'].includes(family)&&n===3;
  };
  const branchCompatible=(grade,branch)=>{
    const f=branchFamily(grade),n=gradeNumber(branch);
    const target=branchFamily(branch);
    // A generic preparatory grade does not prove scientific/literary track.
    // Require the operator to choose an exact live compatible branch.
    const compatible=f==='preparatory'?['science','literary','preparatory'].includes(target):f===target;
    return terminalGrade(grade)&&!!f&&compatible&&(!n||n===gradeNumber(grade));
  };
  const exactBranch=(grade,chosen,options)=>{
    if(!chosen||!branchCompatible(grade,chosen))return '';
    const hits=options.filter(v=>branchCompatible(grade,v)&&normalize(v)===normalize(chosen));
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
  // Only an incomplete record that was never confirmed or sent can be
  // deferred. Ambiguous saves and mismatched identities remain blocking.
  const canDefer=(kind,problem,uncertain,finished)=>kind==='incomplete'&&!!problem&&!uncertain&&!finished;
  return {presetFields,presetRules,endCheckpoint,branchFamily,terminalGrade,branchCompatible,exactBranch,genderFamily,mixedRoster,rosterGender,genderRule,scopedRows,optionScope,compare,compareParts,validParts,index,insertionConfirmed,canDefer};
}
