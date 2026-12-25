import 'package:flutter/material.dart';
import 'school_local_index.dart';

class SchoolLocalIndexScreen extends StatefulWidget {
  final SchoolIndex index;
  final bool demo;
  const SchoolLocalIndexScreen({super.key, required this.index, this.demo = false});
  @override
  State<SchoolLocalIndexScreen> createState() => _SchoolLocalIndexScreenState();
}

class _SchoolLocalIndexScreenState extends State<SchoolLocalIndexScreen> {
  String _query = '', _kind = '';
  bool _duplicates = false;
  late final Set<int> _duplicateRows = widget.index.possibleDuplicates();

  @override
  Widget build(BuildContext context) {
    final entries = widget.index.entries;
    final found = widget.index.search(_query, _kind, duplicatesOnly: _duplicates);
    final missing = entries.where((e) => e.name.isEmpty).length;
    return Directionality(textDirection: TextDirection.rtl, child: Scaffold(
      appBar: AppBar(title: const Text('البحث الشامل وتدقيق القائمة')),
      body: Column(children: [
        Padding(padding: const EdgeInsets.all(12), child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(widget.demo ? 'بيئة تجريبية محلية' :
              'بحث في القوائم المحملة حالياً من المدرسة؛ قد تكون غير مكتملة. لا يجلب سجلات جديدة ولا يغيرها.'),
          const SizedBox(height: 8),
          Text('الطلاب: ${entries.where((e) => e.kind == 'طالب').length} | '
              'المعلمون: ${entries.where((e) => e.kind == 'معلم').length} | '
              'الموظفون: ${entries.where((e) => e.kind == 'موظف').length}',
            style: const TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.bold)),
          Text('سجلات بلا اسم ظاهر: $missing | سجلات مشتبه بتكرارها: ${_duplicateRows.length}'),
          TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search),
            labelText: 'ابحث بالاسم أو الصف أو الشعبة'),
            onChanged: (value) => setState(() => _query = value)),
          DropdownButton<String>(isExpanded: true, value: _kind,
            items: const [DropdownMenuItem(value: '', child: Text('الجميع')),
              DropdownMenuItem(value: 'طالب', child: Text('الطلاب')),
              DropdownMenuItem(value: 'معلم', child: Text('المعلمون')),
              DropdownMenuItem(value: 'موظف', child: Text('الموظفون'))],
            onChanged: (v) => setState(() => _kind = v ?? '')),
          SwitchListTile(contentPadding: EdgeInsets.zero,
            title: const Text('المشتبه بتكرارهم فقط'), value: _duplicates,
            onChanged: (v) => setState(() => _duplicates = v)),
          if (_duplicates) const Text('اشتباه فقط: تطابق رقم وطني متاح أو اسم ثلاثي وتاريخ ولادة مع اختلاف معرف السجل. لا يتم حذف أي سجل.'),
          Text('النتائج: ${found.length}'),
        ])),
        Expanded(child: found.isEmpty ? const Center(child: Text('لا توجد نتائج في القائمة الحالية')) :
          ListView.builder(itemCount: found.length, itemBuilder: (context, i) {
            final index = found[i], entry = entries[index];
            return ListTile(
              leading: Icon(_duplicateRows.contains(index) ? Icons.warning_amber : Icons.person_outline),
              title: Text(entry.name.isEmpty ? 'اسم غير متاح' : entry.name),
              subtitle: Text([entry.kind, entry.stage, entry.room].where((v) => v.isNotEmpty).join(' — ')),
            );
          })),
      ]),
    ));
  }
}
