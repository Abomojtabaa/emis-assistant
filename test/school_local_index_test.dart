import 'package:flutter_test/flutter_test.dart';
import '../lib/school_local_index.dart';
void main() {
  test('search normalizes Arabic and filters record kind', () {
    final index = SchoolIndex(students: [{'id':1,'name':'أحمد علي حسن','stage':'الأول'}],
      teachers: [{'id':1,'name':'احمد علي'}], employees: []);
    expect(index.search('احمد',''), [0,1]);
    expect(index.search('احمد','طالب'), [0]);
    expect(index.search('الاول','طالب'), [0]);
  });
  test('same name is not sufficient to label possible duplicate', () {
    final index = SchoolIndex(students: [
      {'id':1,'name':'أحمد علي حسن','birthDate':'2010-01-01'},
      {'id':2,'name':'احمد علي حسن','birthDate':'2010-01-01'},
      {'id':3,'name':'احمد علي حسن','birthDate':'2011-01-01'},
    ], teachers: [], employees: []);
    expect(index.possibleDuplicates(), {0,1});
    expect(index.search('احمد','طالب',duplicatesOnly:true), [0,1]);
  });
}
