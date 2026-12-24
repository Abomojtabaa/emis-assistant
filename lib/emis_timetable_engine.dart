import 'dart:math';

/// Pure Dart model: no network or Flutter dependencies. All positions are
/// zero-based offsets into the selected working week.
class TimetableAssignment {
  final String id, roomId, room, teacherId, teacher, subjectId, subject;
  final int hours;
  const TimetableAssignment({required this.id, required this.roomId,
    required this.room, required this.teacherId, required this.teacher,
    required this.subjectId, required this.subject, required this.hours});
  TimetableAssignment withHours(int value) => TimetableAssignment(
    id:id, roomId:roomId, room:room, teacherId:teacherId, teacher:teacher,
    subjectId:subjectId, subject:subject, hours:value);
  Map<String,dynamic> toJson()=>{'id':id,'roomId':roomId,'room':room,
    'teacherId':teacherId,'teacher':teacher,'subjectId':subjectId,
    'subject':subject,'hours':hours};
  factory TimetableAssignment.fromJson(Map raw)=>TimetableAssignment(
    id:raw['id'] as String, roomId:raw['roomId'] as String,
    room:raw['room'] as String, teacherId:raw['teacherId'] as String,
    teacher:raw['teacher'] as String, subjectId:raw['subjectId'] as String,
    subject:raw['subject'] as String, hours:raw['hours'] as int);
}

class TimetableProblem {
  final List<String> days;
  final int periods, maxSubjectPerDay;
  final bool blockLate;
  final List<TimetableAssignment> assignments;
  final Map<String,List<int>> blocked;
  final Map<String,int> fixed;
  final Map<String,int> teacherDailyLimits;
  final Map<String,String> resources;
  final Set<String> preferEarlySubjects;
  final int maxPreferredConsecutive;
  const TimetableProblem({required this.days, required this.periods,
    required this.assignments, this.maxSubjectPerDay=2, this.blockLate=true,
    this.blocked=const {},this.fixed=const {},this.teacherDailyLimits=const {},
    this.resources=const {},this.preferEarlySubjects=const {},this.maxPreferredConsecutive=4});
  int get slots=>days.length*periods;
  Map<String,TimetableAssignment> get events=>{
    for(final a in assignments)
      for(var i=0;i<a.hours;i++) '${a.id}:$i':a
  };
  Map<String,dynamic> toJson()=>{'days':days,'periods':periods,
    'maxSubjectPerDay':maxSubjectPerDay,'blockLate':blockLate,
    'assignments':assignments.map((a)=>a.toJson()).toList(),
    'blocked':blocked,'fixed':fixed,'teacherDailyLimits':teacherDailyLimits,
    'resources':resources,'preferEarlySubjects':preferEarlySubjects.toList(),
    'maxPreferredConsecutive':maxPreferredConsecutive};
  factory TimetableProblem.fromJson(Map raw)=>TimetableProblem(
    days:List<String>.from(raw['days'] as List),periods:raw['periods'] as int,
    assignments:(raw['assignments'] as List).map((a)=>TimetableAssignment.fromJson(a as Map)).toList(),
    maxSubjectPerDay:raw['maxSubjectPerDay'] as int? ?? 2,
    blockLate:raw['blockLate'] as bool? ?? true,
    blocked:(raw['blocked'] as Map? ?? {}).map((k,v)=>MapEntry(k as String,List<int>.from(v as List))),
    fixed:Map<String,int>.from(raw['fixed'] as Map? ?? {}),
    teacherDailyLimits:Map<String,int>.from(raw['teacherDailyLimits'] as Map? ?? {}),
    resources:Map<String,String>.from(raw['resources'] as Map? ?? {}),
    preferEarlySubjects:Set<String>.from(raw['preferEarlySubjects'] as List? ?? []),
    maxPreferredConsecutive:raw['maxPreferredConsecutive'] as int? ?? 4);
}

enum TimetableStrategy { greedy, backtracking, tabu, annealing, genetic,
  cpLns, alns, hybrid, hyper, adaptive }
const timetableStrategyLabels=<TimetableStrategy,String>{
  TimetableStrategy.greedy:'Greedy — سريع',
  TimetableStrategy.backtracking:'Backtracking + MRV',
  TimetableStrategy.tabu:'Tabu Search',
  TimetableStrategy.annealing:'Simulated Annealing',
  TimetableStrategy.genetic:'Genetic Search',
  TimetableStrategy.cpLns:'CP-LNS',
  TimetableStrategy.alns:'ALNS',
  TimetableStrategy.hybrid:'Hybrid Metaheuristic',
  TimetableStrategy.hyper:'Hyper-Heuristic',
  TimetableStrategy.adaptive:'Adaptive — اختيار ذكي',
};

class TimetableResult {
  final Map<String,int> placements;
  final int penalty;
  const TimetableResult(this.placements,this.penalty);
}

class TimetableEngine {
  final TimetableProblem problem;
  late final Map<String,TimetableAssignment> events=problem.events;
  TimetableEngine(this.problem);

  bool _late(TimetableAssignment a,int slot) =>
    problem.blockLate && slot%problem.periods>=5 &&
    const ['رياضة','الرياضة','فنية','الفنية','التربية الرياضية',
      'التربية الفنية'].contains(a.subject.trim());

  bool allowed(String id,int slot,Map<String,int> placed) {
    final a=events[id];
    if(a==null || slot<0 || slot>=problem.slots ||
        (problem.fixed.containsKey(id)&&problem.fixed[id]!=slot)) return false;
    if((problem.blocked[a.teacherId]??const <int>[]).contains(slot)||_late(a,slot)) return false;
    var same=0,teacherDaily=0;
    final resource=problem.resources[a.id];
    for(final e in placed.entries){
      if(e.key==id) continue;
      final other=events[e.key];
      if(other==null) return false;
      if(e.value==slot && (other.roomId==a.roomId||other.teacherId==a.teacherId||
          (resource!=null&&resource.isNotEmpty&&problem.resources[other.id]==resource))) return false;
      if(other.teacherId==a.teacherId&&e.value~/problem.periods==slot~/problem.periods) teacherDaily++;
      if(other.roomId==a.roomId && other.subjectId==a.subjectId &&
          e.value~/problem.periods==slot~/problem.periods) same++;
    }
    return same<problem.maxSubjectPerDay&&teacherDaily<(problem.teacherDailyLimits[a.teacherId]??problem.periods);
  }

  /// Independent full validation, not just the generator's search score.
  List<String> validate(Map<String,int> placed,{bool complete=true}){
    final errors=<String>[];
    for(final e in placed.entries){
      if(!allowed(e.key,e.value,placed)){
        errors.add('تعارض أو قيد غير محقق: ${events[e.key]?.subject??e.key} / ${events[e.key]?.room??""}');
      }
    }
    for(final e in problem.fixed.entries){
      if(placed[e.key]!=e.value) errors.add('حصة مثبتة غير محققة: ${events[e.key]?.room??e.key}');
    }
    if(complete){
      final missing=events.keys.where((id)=>!placed.containsKey(id)).length;
      if(missing>0) errors.add('$missing حصة غير موزعة');
    }
    return errors;
  }

  List<String> preflight(){
    final errors=<String>[];
    if(problem.days.isEmpty||problem.days.length>7||
        problem.days.toSet().length!=problem.days.length||
        problem.periods<1||problem.periods>12||
        problem.maxSubjectPerDay<1||problem.maxSubjectPerDay>problem.periods){
      return ['إعدادات الدوام غير صالحة'];
    }
    if(problem.assignments.isEmpty) return ['لا يوجد توزيع للمدرسين'];
    final ids=<String>{};
    final rooms=<String,int>{}, teachers=<String,int>{}, subjects=<String,int>{};
    final roomNames=<String,String>{}, teacherNames=<String,String>{};
    final resourceLoads=<String,int>{};
    if(problem.teacherDailyLimits.values.any((n)=>n<1||n>problem.periods)||
        problem.maxPreferredConsecutive<1) errors.add('حد الحصص اليومية أو المتتالية غير صالح');
    for(final a in problem.assignments){
      if(!ids.add(a.id)||a.roomId.isEmpty||a.teacherId.isEmpty||
          a.subjectId.isEmpty||a.hours<1||a.hours>problem.slots){
        errors.add('توزيع أو نصاب غير صالح: ${a.room} / ${a.subject} / ${a.teacher}');
        continue;
      }
      roomNames[a.roomId]=a.room; teacherNames[a.teacherId]=a.teacher;
      final resource=problem.resources[a.id];
      if(resource!=null&&resource.isNotEmpty) resourceLoads.update(resource,(n)=>n+a.hours,ifAbsent:()=>a.hours);
      rooms.update(a.roomId,(n)=>n+a.hours,ifAbsent:()=>a.hours);
      teachers.update(a.teacherId,(n)=>n+a.hours,ifAbsent:()=>a.hours);
      final key='${a.roomId}|${a.subjectId}';
      subjects.update(key,(n)=>n+a.hours,ifAbsent:()=>a.hours);
      if(subjects[key]!>problem.days.length*problem.maxSubjectPerDay){
        errors.add('نصاب المادة يتجاوز حد التكرار اليومي: ${a.room} / ${a.subject}');
      }
      final available=List.generate(problem.slots,(i)=>i).where((slot)=>
        !(problem.blocked[a.teacherId]??const <int>[]).contains(slot)&&!_late(a,slot)).length;
      if(a.hours>available) errors.add('الأوقات المتاحة لا تكفي: ${a.teacher} / ${a.subject}');
    }
    for(final e in rooms.entries){
      if(e.value>problem.slots) errors.add('${roomNames[e.key]}: مطلوب ${e.value} والمتاح ${problem.slots}');
    }
    for(final e in teachers.entries){
      final blocked=(problem.blocked[e.key]??const <int>[]).where((s)=>s>=0&&s<problem.slots).toSet();
      final limit=problem.teacherDailyLimits[e.key]??problem.periods;
      var available=0;
      for(var d=0;d<problem.days.length;d++){
        final free=problem.periods-blocked.where((s)=>s~/problem.periods==d).length;
        available+=min(limit,free);
      }
      if(e.value>available) errors.add('${teacherNames[e.key]}: النصاب يتجاوز الأوقات المتاحة');
    }
    for(final e in resourceLoads.entries){
      if(e.value>problem.slots) errors.add('المرفق المشترك ${e.key}: مطلوب ${e.value} والمتاح ${problem.slots}');
    }
    if(errors.isNotEmpty) return errors;
    errors.addAll(validate(problem.fixed,complete:false));
    return errors;
  }

  int score(Map<String,int> placed){
    var cost=(events.length-placed.length)*100000;
    final teacherDays=<String,List<int>>{}, roomDays=<String,List<int>>{}, subjectDays=<String,int>{};
    for(final e in placed.entries){
      final a=events[e.key]!;
      final day=e.value~/problem.periods, p=e.value%problem.periods;
      teacherDays.putIfAbsent('${a.teacherId}|$day',()=>[]).add(p);
      roomDays.putIfAbsent('${a.roomId}|$day',()=>[]).add(p);
      if(problem.preferEarlySubjects.contains(a.subjectId)) cost+=p*2;
      subjectDays.update('${a.roomId}|${a.subjectId}|$day',(n)=>n+1,ifAbsent:()=>1);
    }
    for(final group in [teacherDays,roomDays]){
      for(final list in group.values){
        list.sort();
        cost+=(list.last-list.first+1-list.length)*(identical(group,teacherDays)?3:5);
        if(identical(group,teacherDays)){
          var streak=1;
          for(var i=1;i<list.length;i++){
            streak=list[i]==list[i-1]+1?streak+1:1;
            if(streak>problem.maxPreferredConsecutive) cost+=3;
          }
        }
      }
    }
    for(final n in subjectDays.values){if(n>1) cost+=(n-1)*4;}
    return cost;
  }

  List<int> _candidates(String id,Map<String,int> placed,Random random){
    final a=events[id]!;
    final result=List.generate(problem.slots,(i)=>i).where((s)=>allowed(id,s,placed)).toList();
    result.shuffle(random);
    int cost(int slot){
      final day=slot~/problem.periods;
      var n=slot%problem.periods;
      if(problem.preferEarlySubjects.contains(a.subjectId)) n+=(slot%problem.periods)*4;
      for(final e in placed.entries){
        final other=events[e.key]!;
        if(e.value~/problem.periods!=day) continue;
        if(other.roomId==a.roomId&&other.subjectId==a.subjectId) n+=20;
        if(other.teacherId==a.teacherId) n+=2;
      }
      return n;
    }
    result.sort((a,b)=>cost(a).compareTo(cost(b)));
    return result;
  }

  Map<String,int> _fill(Map<String,int> seed,Random random,Stopwatch watch,int budget,
      {bool randomized=true}){
    final placed=Map<String,int>.of(seed);
    final remaining=events.keys.where((id)=>!placed.containsKey(id)).toList();
    if(randomized) remaining.shuffle(random);
    final loads=<String,int>{};
    for(final a in events.values){loads.update(a.teacherId,(n)=>n+1,ifAbsent:()=>1);}
    remaining.sort((a,b){
      final aa=events[a]!,bb=events[b]!;
      return ((loads[bb.teacherId]??0)+(problem.blocked[bb.teacherId]?.length??0))
        .compareTo((loads[aa.teacherId]??0)+(problem.blocked[aa.teacherId]?.length??0));
    });
    for(final id in remaining){
      if(watch.elapsedMilliseconds>=budget) break;
      final candidates=_candidates(id,placed,random);
      if(candidates.isNotEmpty) placed[id]=candidates.first;
    }
    return placed;
  }

  Map<String,int> _destroy(Map<String,int> source,Random random,int count,{bool related=false,bool byTeacher=false}){
    final result=Map<String,int>.of(source);
    final free=result.keys.where((id)=>!problem.fixed.containsKey(id)).toList()..shuffle(random);
    if(related&&free.isNotEmpty){
      final first=events[free.first]!;
      int priority(String id)=>byTeacher?(events[id]!.teacherId==first.teacherId?0:1):
        (events[id]!.roomId==first.roomId?0:1);
      free.sort((a,b)=>priority(a).compareTo(priority(b)));
    }
    for(final id in free.take(count)){result.remove(id);}
    return result;
  }

  Map<String,int> _backtrack(Map<String,int> seed,Random rng,Stopwatch watch,int budget){
    final work=Map<String,int>.of(seed);
    var best=Map<String,int>.of(work),nodes=0;
    bool dfs(){
      if(work.length>best.length) best=Map.of(work);
      if(work.length==events.length) return true;
      if(++nodes>15000||watch.elapsedMilliseconds>=budget) return false;
      String? chosen;
      List<int>? choices;
      for(final id in events.keys.where((id)=>!work.containsKey(id))){
        final c=_candidates(id,work,rng);
        if(c.isEmpty) return false;
        if(choices==null||c.length<choices.length){chosen=id;choices=c;}
        if(c.length==1) break;
        if(watch.elapsedMilliseconds>=budget) return false;
      }
      if(chosen==null||choices==null) return false;
      for(final slot in choices){
        work[chosen]=slot;
        if(dfs()) return true;
        work.remove(chosen);
        if(watch.elapsedMilliseconds>=budget||nodes>15000) break;
      }
      return false;
    }
    // Avoid stack depth on very large schools; retain bounded MRV repair.
    if(events.length-seed.length<=90) dfs();
    return best;
  }

  TimetableResult solve(TimetableStrategy strategy,{int milliseconds=10000,int seed=1,
      Map<String,int>? initial}){
    final errors=preflight();
    if(errors.isNotEmpty) throw StateError(errors.join('\n'));
    final rng=Random(seed),watch=Stopwatch()..start();
    final budget=milliseconds.clamp(100,300000).toInt();
    var current=_fill(problem.fixed,rng,watch,budget,randomized:false);
    if(initial!=null&&validate(initial,complete:false).isEmpty&&score(initial)<score(current)){
      current=Map.of(initial);
    }
    var best=Map<String,int>.of(current),bestScore=score(best);
    if(strategy==TimetableStrategy.greedy) return TimetableResult(best,bestScore);
    final tabu=<String>{}, population=<Map<String,int>>[Map.of(best)];
    var iteration=0,stale=0;
    final operatorWeights=[1.0,1.0,1.0];
    int chooseOperator(){
      var draw=rng.nextDouble()*operatorWeights.fold<double>(0,(a,b)=>a+b);
      for(var i=0;i<operatorWeights.length;i++){
        draw-=operatorWeights[i];if(draw<=0)return i;
      }
      return 2;
    }
    while(watch.elapsedMilliseconds<budget){
      iteration++;
      var mode=strategy;
      if(mode==TimetableStrategy.adaptive||mode==TimetableStrategy.hyper||mode==TimetableStrategy.hybrid){
        final modes=const [TimetableStrategy.cpLns,TimetableStrategy.alns,
          TimetableStrategy.annealing,TimetableStrategy.tabu,TimetableStrategy.genetic,
          TimetableStrategy.backtracking];
        mode=modes[(strategy==TimetableStrategy.adaptive?stale+iteration:iteration)%modes.length];
      }
      final count=max(1,min(60,((events.length)*(mode==TimetableStrategy.alns?
          (0.03+rng.nextDouble()*.17):.07)).ceil()));
      final op=mode==TimetableStrategy.alns?chooseOperator():0;
      var seedMap=_destroy(current,rng,count,
        related:mode==TimetableStrategy.cpLns||(mode==TimetableStrategy.alns&&op!=2),
        byTeacher:op==1);
      if(stale>25&&iteration%12==0) seedMap=Map.of(problem.fixed);
      if(mode==TimetableStrategy.genetic&&population.length>1){
        final a=population[rng.nextInt(population.length)],b=population[rng.nextInt(population.length)];
        seedMap=Map.of(problem.fixed);
        for(final id in events.keys){
          if(seedMap.containsKey(id)) continue;
          final p=(rng.nextBool()?a:b)[id];
          if(p!=null&&rng.nextDouble()>.08&&allowed(id,p,seedMap)) seedMap[id]=p;
        }
      }
      Map<String,int> next;
      if((mode==TimetableStrategy.backtracking||mode==TimetableStrategy.cpLns)&&events.length-seedMap.length<=90){
        next=_backtrack(seedMap,rng,watch,min(budget,watch.elapsedMilliseconds+300));
        if(next.length<events.length) next=_fill(next,rng,watch,budget);
      }else{
        next=_fill(seedMap,rng,watch,budget);
      }
      final value=score(next),old=score(current);
      if(mode==TimetableStrategy.alns){
        operatorWeights[op]=max(.2,operatorWeights[op]*.92+(value<bestScore?2.0:value<old ? .7 : .05));
      }
      if(value<bestScore){best=Map.of(next);bestScore=value;stale=0;}else{stale++;}
      if(mode==TimetableStrategy.genetic){
        population.add(Map.of(next));population.sort((a,b)=>score(a).compareTo(score(b)));
        if(population.length>8) population.removeLast();
      }
      final signature=next.entries.map((e)=>'${e.key}:${e.value}').toList()..sort();
      final sig=signature.join(',');
      final forbidden=mode==TimetableStrategy.tabu&&tabu.contains(sig);
      final temperature=max(1.0,100.0*(1-watch.elapsedMilliseconds/budget));
      if(!forbidden&&(value<=old||
          (mode==TimetableStrategy.annealing&&rng.nextDouble()<exp((old-value)/temperature))||
          (stale>25&&iteration%12==0))){
        current=next;
        if(mode==TimetableStrategy.tabu){
          tabu.add(sig);if(tabu.length>30) tabu.remove(tabu.first);
        }
      }
      if(bestScore==0) break;
    }
    return TimetableResult(best,bestScore);
  }

  /// Atomic same-class swap. A rejected edit leaves the previous map intact.
  Map<String,int>? move(Map<String,int> placed,String event,int slot){
    final a=events[event],old=placed[event];
    if(a==null||old==null||problem.fixed.containsKey(event)) return null;
    final next=Map<String,int>.of(placed)..remove(event);
    String? other;
    for(final e in next.entries){
      if(e.value==slot&&events[e.key]?.roomId==a.roomId){other=e.key;break;}
    }
    if(other!=null){
      if(problem.fixed.containsKey(other)) return null;
      next.remove(other);
    }
    next[event]=slot;
    if(other!=null) next[other]=old;
    return validate(next,complete:false).isEmpty?next:null;
  }
}
