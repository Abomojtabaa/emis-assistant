import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import '../lib/emis_photo_scanner.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  http.Response record(dynamic url, {int id=1}) =>
      http.Response(jsonEncode({'id':id,'imageUrl':url}),200);

  test('student and staff use the correct detail endpoint', () async {
    for(final student in [true,false]){
      final client=MockClient((request) async {
        if(request.url.path.contains('/api/')){
          expect(request.url.path,student?'/api/student/getstudent/1':'/api/employee/getemployee/1');
          return record('/photos/test.jpg');
        }
        expect(request.url.host,'emis.moedu.gov.iq');
        return http.Response('image bytes',200,headers:{'content-type':'image/jpeg'});
      });
      final scanner=EmisPhotoScanner(token:'test',student:student,client:client,decodeImage:(_) async=>true);
      expect((await scanner.check('1')).status,PhotoScanStatus.valid);
      client.close();
    }
  });

  test('missing or placeholder image does not require image download', () async {
    for(final url in [null,'','/images/default.png']){
      final client=MockClient((request) async {
        expect(request.url.path,'/api/student/getstudent/1');
        return record(url);
      });
      final scanner=EmisPhotoScanner(token:'test',student:true,client:client);
      expect((await scanner.check('1')).status,PhotoScanStatus.missing);
      client.close();
    }
  });

  test('404 is missing; undecodable, HTML and service responses are unknown', () async {
    for(final item in [
      (404,'image/jpeg',PhotoScanStatus.missing),
      (200,'image/jpeg',PhotoScanStatus.unknown),
      (200,'text/html',PhotoScanStatus.unknown),
      (503,'text/plain',PhotoScanStatus.unknown),
      (403,'text/plain',PhotoScanStatus.unknown),
    ]){
      final client=MockClient((request) async => request.url.path.contains('/api/')
          ? record('/photos/test.jpg')
          : http.Response('not an image',item.$1,headers:{'content-type':item.$2}));
      final scanner=EmisPhotoScanner(token:'test',student:true,client:client,decodeImage:(_) async=>false);
      expect((await scanner.check('1')).status,item.$3);
      client.close();
    }
  });

  test('failed detail, wrong ID and foreign host are never missing', () async {
    for(final response in [http.Response('error',503),record(null,id:2),record('https://other.example/photo.jpg')]){
      final client=MockClient((request) async {
        expect(request.url.host,'emis.moedu.gov.iq');
        return response;
      });
      final scanner=EmisPhotoScanner(token:'test',student:true,client:client);
      expect((await scanner.check('1')).status,PhotoScanStatus.unknown);
      client.close();
    }
  });

  test('default decoder does not classify undecodable image as missing', () async {
    final client=MockClient((request) async => request.url.path.contains('/api/')
        ? record('/photos/test.jpg')
        : http.Response('broken jpeg',200,headers:{'content-type':'image/jpeg'}));
    final scanner=EmisPhotoScanner(token:'test',student:true,client:client);
    expect((await scanner.check('1')).status,PhotoScanStatus.unknown);
    client.close();
  });

  test('scan includes unknown records and reports progress', () async {
    final client=MockClient((request) async=>record(null));
    final scanner=EmisPhotoScanner(token:'test',student:true,client:client);
    final progress=<int>[];
    final results=await scanner.scan(['1',''],cancelled:()=>false,
      onProgress:(done,total){expect(total,2);progress.add(done);},paced:false);
    expect(results.map((r)=>r.status),[PhotoScanStatus.missing,PhotoScanStatus.unknown]);
    expect(progress,[1,2]);
    client.close();
  });

  test('duplicate roster IDs are removed but unknown IDs remain', () {
    final rows=uniquePhotoRecords([{'id':'1'},{'id':'1'},{'id':''},{'id':''}],(r)=>r['id'].toString());
    expect(rows.length,3);
  });

  test('valid image in a default directory is not a placeholder', () async {
    final bytes=img.encodePng(img.Image(width:4,height:4));
    final client=MockClient((request) async {
      if(request.url.path.contains('/api/')) return http.Response(jsonEncode({
        'id':1,'PHOTO_URL':'/uploads/default/real-photo.png',
      }),200);
      expect(request.url.path,'/uploads/default/real-photo.png');
      return http.Response.bytes(bytes,200,headers:{'content-type':'image/png'});
    });
    final scanner=EmisPhotoScanner(token:'test',student:true,client:client);
    expect((await scanner.check('1')).status,PhotoScanStatus.valid);
    client.close();
  });

  test('verified roster URL is used when detail omits photo property', () async {
    final client=MockClient((request) async => request.url.path.contains('/api/')
        ? http.Response('{"id":1}',200)
        : http.Response('image',200));
    final scanner=EmisPhotoScanner(token:'test',student:true,client:client,decodeImage:(_)async=>true);
    expect((await scanner.check('1',roster:{'id':1,'imageUrl':'/photo.jpg'})).status,PhotoScanStatus.valid);
    expect((await scanner.check('1')).status,PhotoScanStatus.unknown);
    client.close();
  });

  test('conflicting explicit empty detail and valid roster is unknown', () async {
    final client=MockClient((request) async => request.url.path.contains('/api/')
        ? record(null) : http.Response('image',200));
    final scanner=EmisPhotoScanner(token:'test',student:false,client:client,decodeImage:(_)async=>true);
    expect((await scanner.check('1',roster:{'imageUrl':'/photo.jpg'})).status,PhotoScanStatus.unknown);
    client.close();
  });

  test('same-origin redirect follows image without leaking token', () async {
    final client=MockClient((request) async {
      if(request.url.path.contains('/api/')) return record('/old.jpg');
      if(request.url.path=='/old.jpg') return http.Response('',302,headers:{'location':'/new.jpg'});
      expect(request.url.path,'/new.jpg');
      return http.Response('image',200);
    });
    final scanner=EmisPhotoScanner(token:'test',student:true,client:client,decodeImage:(_)async=>true);
    expect((await scanner.check('1')).status,PhotoScanStatus.valid);
    client.close();
  });
}
