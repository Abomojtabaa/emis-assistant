import 'dart:convert';
import 'emis_http.dart' as http;
import 'emis_options.dart';

typedef InfraRow = Map<String, dynamic>;
enum InfraKind { buildings, appendices, hostings, assets }

/// Uses the authenticated session, centralized HTTPS transport, refresh,
/// read retries and mutation invalidation. No automatic mutation replay.
class InfrastructureApi {
  InfrastructureApi(this.token, String schoolId, {http.Client? client})
      : school = int.parse(schoolId),
        _client = client ?? http.sessionClient(
          timeout: const Duration(seconds: 30), readRetries: 1) {
    if (school <= 0 || token.trim().isEmpty) throw ArgumentError('جلسة المدرسة غير صالحة');
  }
  final String token;
  final int school;
  final http.Client _client;
  void close() => _client.close();
  Map<String,String> get _headers => {
    'Authorization': token.trim().toLowerCase().startsWith('bearer ')
        ? token.trim() : 'Bearer ${token.trim()}',
    'Accept':'application/json','Content-Type':'application/json',
    'Cache-Control':'no-cache','Pragma':'no-cache',
  };
  Future<dynamic> _request(String path,{Map<String,String>? query,InfraRow? body}) async {
    final uri = Uri.https('emis.moedu.gov.iq','/api/$path',query);
    final response = body == null ? await _client.get(uri,headers:_headers)
        : await _client.post(uri,headers:_headers,body:jsonEncode(body));
    final status=response.statusCode;
    if(status<200||status>=300) throw StateError(status==403?'لا توجد صلاحية (403)':
      status==401?'تعذر التحقق من الجلسة (401)':'رفض EMIS الطلب (HTTP $status)');
    if(body!=null&&response.bodyBytes.isEmpty)return null;
    if(response.bodyBytes.isEmpty)throw const FormatException('استجابة فارغة');
    return jsonDecode(utf8.decode(response.bodyBytes));
  }
  static InfraRow record(dynamic raw){
    if(raw is! Map)throw const FormatException('بنية بيانات غير مطابقة');
    return InfraRow.from(raw);
  }
  static List<InfraRow> rows(dynamic raw){
    if(raw is! List||raw.any((e)=>e is! Map))throw const FormatException('قائمة غير مطابقة');
    return raw.map(record).toList();
  }
  static int? id(dynamic value){
    final n=int.tryParse('$value');return n!=null&&n>0?n:null;
  }
  static List<InfraRow> choices(dynamic raw)=>EmisOptions.parseList(raw)
      .where((r)=>!EmisOptions.isPlaceholderOption(r)).toList();
  static const _paths={
    InfraKind.buildings:'realestate/getallrealestates',
    InfraKind.appendices:'buildingappendix/getallappendices',
    InfraKind.hostings:'infrastructureschoolsharing/gethostings',
    InfraKind.assets:'asset/getallassets',
  };
  Future<List<InfraRow>> list(InfraKind kind)async{
    final path=_paths[kind]!,q={'schoolId':'$school'};
    if(kind==InfraKind.hostings)return rows(await _request(path,query:{...q,'activeOnly':'false'}));
    if(kind==InfraKind.assets)return rows(await _request(path,query:q));
    final result=<InfraRow>[],ids=<int>{};
    for(var page=1;page<=500;page++){
      final raw=record(await _request(path,query:{...q,'page':'$page','rowsPerPage':'20',
        'sortBy':'id','sortOrder':'desc'}));
      final batch=rows(raw['data']);
      final total=int.tryParse('${record(raw['meta'])['totalCount']}');
      if(total==null||total<0)throw const FormatException('عدد السجلات غير صالح');
      for(final row in batch){
        final key=id(row['id']);
        if(key==null||!ids.add(key))throw StateError('تكررت بيانات القائمة');
        result.add(row);
      }
      if(result.length>=total)return result;
      if(batch.isEmpty)break;
    }
    throw StateError('لم يكتمل تحميل القائمة');
  }
  Future<InfraRow> summary()async=>record(await _request(
      'realestate/getrealestatessummary',query:{'schoolId':'$school'}));
  Future<InfraRow> schoolInfo()async{
    final r=record(await _request('school/getschool/$school'));
    if(id(r['id'])!=school)throw StateError('تعذر تأكيد المدرسة');
    return r;
  }
  Future<InfraRow> entity()async{
    final r=record(await _request('MinistryEntity/getministryentityinformation/$school'));
    if(id(r['id'])!=school)throw StateError('تعذر تأكيد الجهة');
    return r;
  }
  Future<List<InfraRow>> schools([String search=''])async=>rows(await _request(
    search.trim().isEmpty?'MinistryEntity/GetMinistryEntitiesWithSchools':
      'MinistryEntity/SearchAndGetMinistryEntitiesWithSchools/${search.trim()}'));
  Future<List<InfraRow>> catalog(String name)async=>choices(await _request('selectoption/$name'));
  Future<List<InfraRow>> landSearch(String q)async=>q.trim().length<2?[]:
      choices(await _request('infrastructureland/searchlands/${q.trim()}'));
  Future<List<InfraRow>> employeeSearch(String q)async=>q.trim().length<2?[]:
      choices(await _request('selectoption/getemployeesbyschool/$school/${q.trim()}'));
  Future<List<InfraRow>> geography()async=>rows(await _request('CountryStructure/getcountrystructure'));
  Future<InfraRow> land(int key)async{
    final r=record(await _request('infrastructureland/getland/$key'));
    if(id(r['id'])!=key)throw StateError('بيانات الأرض غير مطابقة');return r;
  }
  Future<InfraRow> building(int key)async{
    final r=record(await _request('realestate/getrealestate/$key'));
    if(id(r['id'])!=key||id(r['assignedSchoolId'])!=school)
      throw StateError('تعذر تأكيد ارتباط البناية بالمدرسة الحالية');
    return r;
  }
  Future<Map<String,List<InfraRow>>> catalogs(InfraKind kind)async{
    final groups=<String,List<InfraRow>>{};
    String endpoint;
    Map<String,String> names={};
    switch(kind){
      case InfraKind.buildings:
        endpoint='realestate/getallbuildingsoptions';
        names={'affiliation':'عائدية البناية','numberOfClassRoomsByDesign':'NumberOfClassRooms',
          'buildingMaterials':'BuildingMaterial','currentStatus':'BuildingConditionStatus',
          'fenceType':'FenceType','fenceStatus':'FenceStatus'};
        break;
      case InfraKind.appendices:
        endpoint='buildingappendix/getallappendicesoptions';break;
      case InfraKind.assets:
        endpoint='asset/getallassetsoptions';
        names={'name':'اسم الأصل','assetType':'نوع الأصل','currentStatus':'AssetStatus'};break;
      case InfraKind.hostings:return groups;
    }
    final combined=await Future.wait<dynamic>([_request(endpoint),...names.values.map(catalog)]);
    for(final e in record(combined.first).entries){groups[e.key]=choices(e.value);}
    var i=1;
    for(final k in names.keys){
      final options=combined[i++] as List<InfraRow>;
      if(options.isEmpty)throw StateError('تعذر تحميل الخيارات من EMIS: $k');
      groups[k]=options;
    }
    return groups;
  }

  static const landFields=[
    'landOwnershipStatus','landAffiliation','otherAffiliationName','coordinates','governorate',
    'directorate','district','subdistrict','neighborhood','locality','alley','nearestLandmark',
    'areaName','areaNumber','plotNumber','landPlotType','deedType','otherDeedTypeName',
    'deedNumber','plotArea','plotShape','owningSchoolName','hasWater','hasElectricity',
    'hasSewage','isAllocatedForSchool','hasConstructionProject','projectName','projectStatus',
    'projectNotImplementedReason','isEncroached','encroachmentType','partialEncroachmentType',
    'encroachingParty','encroachingPartyName','additionalNotes','ministryEntityId'];
  static const buildingFields=[
    'name','buildingMaterials','affiliation','landNumber','areaNumber','areaName','coordinates',
    'infrastructureLandId','numberOfClassRoomsByDesign','extraClassRooms','numberOfNoneStudyingRooms',
    'numberOfFloors','constructionDate','isInUse','fenceType','fenceStatus','isExpandible',
    'hasPlayYard','hasGarden','hasIndependentActivityHall','ministryEntityId','assignedSchoolId',
    'isDisabled','hasServiceWing','additionalNotes','otherAffiliationName'];
  static const appendixFields=[
    'id','ministryEntityId','appendixType','name','roomPlace','roomId','responsibleEmployeeId',
    'responsibleName','capacity','area','labType','libraryType','canteenPlaceType','hasGames',
    'booksCount','committeeHeadName','committeeMembers','investorName','notes','isDisabled'];
  static const assetFields=[
    'name','serialNumber','quantity','assetType','schoolId','realEstateId','wing','roomId',
    'purchaseDate','serviceStartDate','source','entryVoucherNumber','entryVoucherDate',
    'exitVoucherNumber','exitVoucherDate','notes','ownershipType','isDisabled','currentStatus'];
  static InfraRow payload(InfraRow v,List<String> fields)=>{for(final k in fields)k:v[k]};
  Future<void> verifyAddBuilding()async{
    final info=await schoolInfo();
    if('${info['independence']}'=='2'||(await summary())['canAddBuilding']!=true)
      throw StateError('إضافة بناية غير متاحة لهذه المدرسة');
  }
  Future<int> addLand(InfraRow values)async{
    final owner=id((await entity())['ancestorGDOId']);
    if(owner==null||id(values['ministryEntityId'])!=owner)throw StateError('عائدية الأرض غير مؤكدة');
    final r=record(await _request('infrastructureland/addland',body:payload(values,landFields)));
    final key=id(r['id']);
    if(key==null)throw StateError('لم يؤكد EMIS رقم الأرض؛ تحقق قبل إعادة الحفظ');
    return key;
  }
  Future<void> saveBuilding(InfraRow v,{InfraRow? original})async{
    final e=await entity(),owner=id(v['ministryEntityId']);
    if(owner==null||!{school,id(e['ancestorGDOId'])}.contains(owner)||
        id(v['assignedSchoolId'])!=school||id(v['infrastructureLandId'])==null)
      throw StateError('تعذر تأكيد عائدية البناية أو المدرسة أو الأرض');
    final body=payload(v,buildingFields);
    if(original==null){
      await verifyAddBuilding();
      body['CurrentStatus']=v['currentStatus'];body['StatusReason']=null;body['isDisabled']=false;
    }else{
      final key=id(original['id']);if(key==null)throw StateError('رقم البناية غير صالح');
      final before=await building(key);
      if(before['canManage']!=true||before['isDisabled']==true||
          before['lastUpdateAt']!=original['lastUpdateAt']||
          before['currentStatus']!=original['currentStatus'])
        throw StateError('تغيرت بيانات البناية أو صلاحيتها، أعد تحميلها');
      body['id']=key;body['isDisabled']=before['isDisabled'];
    }
    await _request(original==null?'realestate/addrealestate':'realestate/updaterealestate',body:body);
  }
  Future<void> addAppendix(InfraRow v)async{
    final body=payload(v,appendixFields);
    body['id']=0;body['ministryEntityId']=school;body['isDisabled']=false;
    await _request('buildingappendix/addappendix',body:body);
  }
  Future<void> addAsset(InfraRow v)async{
    if(id(v['quantity'])==null)throw StateError('الكمية غير صالحة');
    final body=payload(v,assetFields);
    body['schoolId']=school;body['isDisabled']=false;
    if(body['ownershipType']==1){
      final key=id(body['realEstateId']);if(key==null)throw StateError('اختر البناية');
      final b=await building(key);
      if(b['canManage']!=true||b['isDisabled']==true)throw StateError('البناية غير متاحة للإدارة');
    }else if(body['ownershipType']==2){body['realEstateId']=null;}
    else{throw StateError('عائدية الأصل غير صالحة');}
    await _request('asset/addasset',body:body);
  }
}
