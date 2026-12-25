import 'emis_page_design.dart';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'selfie_background_remover.dart';

import 'platform_image_picker.dart';
import 'sensitive_feature_disclosure.dart';

class GuestGroupPhotosScreen extends StatefulWidget {
  final List<Map<String, String>> students;
  final List<Map<String, String>> teachers;
  final List<Map<String, String>> employees;
  final Future<void> Function() onSaveRecords;

  const GuestGroupPhotosScreen({
    super.key,
    required this.students,
    required this.teachers,
    required this.employees,
    required this.onSaveRecords,
  });

  @override
  State<GuestGroupPhotosScreen> createState() => _GuestGroupPhotosScreenState();
}

class _GuestGroupPhotosScreenState extends State<GuestGroupPhotosScreen> {
  static const _studentType = 'student';
  static const _teacherType = 'teacher';
  static const _employeeType = 'employee';

  String _type = _studentType;
  String _search = '';
  bool _saving = false;
  bool _removingBackground = false;
  File? _pendingImage;
  final Set<String> _selectedPeople = <String>{};

  List<Map<String, String>> get _people {
    switch (_type) {
      case _teacherType:
        return widget.teachers;
      case _employeeType:
        return widget.employees;
      default:
        return widget.students;
    }
  }

  String get _typeLabel => _type == _teacherType
      ? 'المعلمين'
      : _type == _employeeType
          ? 'الموظفين'
          : 'الطلاب';

  List<Map<String, String>> get _filteredPeople {
    final query = _search.trim().toLowerCase();
    if (query.isEmpty) return _people;
    return _people.where((person) =>
        (person['name'] ?? '').toLowerCase().contains(query) ||
        (person['id'] ?? '').toLowerCase().contains(query)).toList();
  }

  List<Map<String, String>> get _selectedRecords =>
      _people.where((person) => _selectedPeople.contains(person['id'])).toList();

  void _showMessage(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(message),
        backgroundColor: error ? Colors.red.shade800 : Colors.green.shade800,
      ));
  }

  Future<XFile?> _pickImage({required bool camera}) async {
    if (camera) {
      final disclosed = await showEmisSensitiveFeatureDisclosure(
        preferenceKey: 'guest_demo_batch_camera_disclosure_v1',
        title: 'التقاط صورة',
        message: 'سيتم استخدام الكاميرا بعد موافقتك لالتقاط صورة للشخص أو المجموعة المحددة. '
            'تُحفظ الصورة داخل مساحة التطبيق على هذا الجهاز فقط، '
            'ولا تُرفع إلى أي خادم أو تُرسل إلى نظام EMIS. '
            'احرص على الحصول على موافقة الشخص قبل التقاط صورته.',
      );
      if (!disclosed || !mounted) return null;
      final permission = await Permission.camera.request();
      if (!permission.isGranted) {
        _showMessage('لم يتم منح إذن الكاميرا.', error: true);
        return null;
      }
      return ImagePicker().pickImage(
        source: ImageSource.camera,
        imageQuality: 90,
        maxWidth: 2500,
        maxHeight: 2500,
      );
    }
    return pickEmisImage(
      source: ImageSource.gallery,
      imageQuality: 90,
      maxWidth: 2500,
      maxHeight: 2500,
    );
  }

  Future<List<XFile>> _pickMultipleImages() =>
      pickEmisImages(imageQuality: 90);

  Future<Directory> _photoDirectory() async {
    final documents = await getApplicationDocumentsDirectory();
    final directory = Directory(
      '${documents.path}${Platform.pathSeparator}guest_person_photos',
    );
    await directory.create(recursive: true);
    return directory;
  }

  String _safeExtension(String path) {
    final extension = path.toLowerCase().split('.').last;
    return const {'jpg', 'jpeg', 'png', 'webp'}.contains(extension)
        ? extension
        : 'jpg';
  }

  Future<String> _copyPhoto(XFile image, String personId, int index) async {
    final directory = await _photoDirectory();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final file = File(
      '${directory.path}${Platform.pathSeparator}${personId}_$stamp$index.${_safeExtension(image.path)}',
    );
    await File(image.path).copy(file.path);
    return file.path;
  }

  Future<void> _chooseSinglePhoto({required bool camera}) async {
    if (_saving) return;
    if (_selectedRecords.isEmpty) {
      _showMessage('حدد شخصاً واحداً أو مجموعة أشخاص أولاً.', error: true);
      return;
    }
    try {
      final picked = await _pickImage(camera: camera);
      if (picked == null || !mounted) return;
      setState(() => _pendingImage = File(picked.path));
    } catch (error) {
      _showMessage('تعذر اختيار الصورة: $error', error: true);
    }
  }

  Future<void> _removePendingBackground() async {
    final source = _pendingImage;
    if (source == null || _removingBackground || _saving) return;
    setState(() => _removingBackground = true);
    try {
      final result = await SelfieBackgroundRemover.removeBackground(source);
      if (result == null || !await result.exists()) {
        throw StateError('تعذر إنشاء صورة معالجة.');
      }
      if (!mounted) return;
      setState(() => _pendingImage = result);
      _showMessage('تمت معالجة الخلفية محلياً. راجع الصورة قبل حفظها.');
    } catch (error) {
      _showMessage('تعذرت معالجة الخلفية: $error', error: true);
    } finally {
      if (mounted) setState(() => _removingBackground = false);
    }
  }

  Future<void> _saveSinglePhoto() async {
    final image = _pendingImage;
    final records = List<Map<String, String>>.from(_selectedRecords);
    if (image == null || records.isEmpty || _saving) {
      if (records.isEmpty) {
        _showMessage('حدد الأشخاص الذين تريد إسناد الصورة إليهم.', error: true);
      }
      return;
    }

    final oldPaths = records.map((person) => person['photoPath'] ?? '').toList();
    final oldUpdated =
        records.map((person) => person['photoUpdatedAt'] ?? '').toList();
    final newPaths = <String>[];
    setState(() => _saving = true);

    try {
      // تُنشأ نسخة مستقلة لكل سجل حتى يمكن حذف صورة شخص دون التأثير في الآخرين.
      for (var index = 0; index < records.length; index++) {
        final person = records[index];
        final newPath = await _copyPhoto(
          XFile(image.path),
          person['id'] ?? 'person',
          index,
        );
        newPaths.add(newPath);
        person['photoPath'] = newPath;
        person['photoUpdatedAt'] = DateTime.now().toIso8601String();
      }

      await widget.onSaveRecords();

      for (final oldPath in oldPaths) {
        if (oldPath.isEmpty) continue;
        try {
          final oldFile = File(oldPath);
          if (await oldFile.exists()) await oldFile.delete();
        } catch (_) {}
      }

      if (!mounted) return;
      setState(() {
        _pendingImage = null;
        _saving = false;
      });
      _showMessage(
        records.length == 1
            ? 'تم حفظ صورة ${records.first['name'] ?? 'الشخص'} محلياً.'
            : 'تم إسناد الصورة وحفظها لعدد ${records.length} من الأشخاص.',
      );
    } catch (error) {
      for (var index = 0; index < records.length; index++) {
        if (oldPaths[index].isEmpty) {
          records[index].remove('photoPath');
        } else {
          records[index]['photoPath'] = oldPaths[index];
        }
        if (oldUpdated[index].isEmpty) {
          records[index].remove('photoUpdatedAt');
        } else {
          records[index]['photoUpdatedAt'] = oldUpdated[index];
        }
      }
      for (final path in newPaths) {
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      if (mounted) {
        setState(() => _saving = false);
        _showMessage('تعذر حفظ الصورة: $error', error: true);
      }
    }
  }

  Future<void> _importMultiplePhotos() async {
    if (_saving) return;
    final records = _selectedRecords;
    if (records.isEmpty) {
      _showMessage('حدد الأشخاص أولاً ثم اختر الصور بالترتيب نفسه.', error: true);
      return;
    }
    try {
      final images = await _pickMultipleImages();
      if (images.isEmpty || !mounted) return;
      if (images.length != records.length) {
        _showMessage(
          'عدد الصور (${images.length}) يجب أن يساوي عدد الأشخاص المحددين (${records.length}). '
          'أعد التحديد أو اختر الصور مرة أخرى.',
          error: true,
        );
        return;
      }
      setState(() => _saving = true);
      final directory = await _photoDirectory();
      final newPaths = <String>[];
      final oldPaths = records.map((person) => person['photoPath'] ?? '').toList();
      final oldUpdated = records.map((person) => person['photoUpdatedAt'] ?? '').toList();
      try {
        for (var index = 0; index < records.length; index++) {
          final person = records[index];
          final image = images[index];
          final stamp = DateTime.now().microsecondsSinceEpoch;
          final file = File(
            '${directory.path}${Platform.pathSeparator}${person['id'] ?? 'person'}_$stamp$index.${_safeExtension(image.path)}',
          );
          await File(image.path).copy(file.path);
          newPaths.add(file.path);
          person['photoPath'] = file.path;
          person['photoUpdatedAt'] = DateTime.now().toIso8601String();
        }
        await widget.onSaveRecords();
      } catch (error) {
        for (var index = 0; index < records.length; index++) {
          if (oldPaths[index].isEmpty) {
            records[index].remove('photoPath');
          } else {
            records[index]['photoPath'] = oldPaths[index];
          }
          if (oldUpdated[index].isEmpty) {
            records[index].remove('photoUpdatedAt');
          } else {
            records[index]['photoUpdatedAt'] = oldUpdated[index];
          }
        }
        for (final path in newPaths) {
          try {
            final file = File(path);
            if (await file.exists()) await file.delete();
          } catch (_) {}
        }
        rethrow;
      }
      for (final oldPath in oldPaths) {
        if (oldPath.isEmpty) continue;
        try {
          final file = File(oldPath);
          if (await file.exists()) await file.delete();
        } catch (_) {}
      }
      if (!mounted) return;
      setState(() {
        _selectedPeople.clear();
        _pendingImage = null;
        _saving = false;
      });
      _showMessage('تم إسناد وحفظ الصور محلياً لعدد ${records.length} من الأشخاص.');
    } catch (error) {
      if (mounted) {
        setState(() => _saving = false);
        _showMessage('تعذر استيراد الصور: $error', error: true);
      }
    }
  }

  Future<void> _deletePersonPhoto(Map<String, String> person) async {
    final path = person['photoPath'] ?? '';
    if (path.isEmpty || _saving) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('حذف الصورة'),
        content: Text('هل تريد حذف صورة ${person['name'] ?? 'هذا الشخص'}؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    final oldUpdated = person['photoUpdatedAt'];
    person.remove('photoPath');
    person.remove('photoUpdatedAt');
    try {
      await widget.onSaveRecords();
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {}
      if (mounted) setState(() {});
      _showMessage('تم حذف الصورة من السجل التجريبي.');
    } catch (error) {
      person['photoPath'] = path;
      if (oldUpdated != null) person['photoUpdatedAt'] = oldUpdated;
      if (mounted) {
        setState(() {});
        _showMessage('تعذر حذف الصورة: $error', error: true);
      }
    }
  }

  Widget _personList() {
    final people = _filteredPeople;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          onChanged: (value) => setState(() => _search = value),
          decoration: const InputDecoration(
            prefixIcon: Icon(Icons.search),
            hintText: 'ابحث بالاسم أو الرقم التعريفي',
            isDense: true,
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text('المحدد: ${_selectedPeople.length} من ${people.length}'),
            const Spacer(),
            TextButton(
              onPressed: people.isEmpty
                  ? null
                  : () => setState(() {
                        final ids = people
                            .map((person) => person['id'] ?? '')
                            .where((id) => id.isNotEmpty);
                        if (ids.every(_selectedPeople.contains)) {
                          _selectedPeople.removeAll(ids);
                        } else {
                          _selectedPeople.addAll(ids);
                        }
                      }),
              child: const Text('تحديد / إلغاء الكل'),
            ),
          ],
        ),
        Container(
          constraints: const BoxConstraints(maxHeight: 340),
          decoration: BoxDecoration(
            border: Border.all(color: Theme.of(context).dividerColor),
            borderRadius: BorderRadius.circular(12),
          ),
          child: people.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(18),
                    child: Text('لا توجد سجلات ضمن هذه القائمة.'),
                  ),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: people.length,
                  itemBuilder: (context, index) {
                    final person = people[index];
                    final id = person['id'] ?? '';
                    final path = person['photoPath'] ?? '';
                    final file = path.isEmpty ? null : File(path);
                    final hasPhoto = file != null && file.existsSync();
                    return CheckboxListTile(
                      dense: true,
                      value: _selectedPeople.contains(id),
                      secondary: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            backgroundColor: Theme.of(context)
                                .colorScheme.surfaceContainerHighest,
                            backgroundImage: hasPhoto ? FileImage(file!) : null,
                            child: hasPhoto
                                ? null
                                : const Icon(Icons.person_outline),
                          ),
                          if (hasPhoto)
                            IconButton(
                              tooltip: 'حذف الصورة',
                              onPressed: () => _deletePersonPhoto(person),
                              icon: const Icon(Icons.delete_outline, color: Colors.red),
                            ),
                        ],
                      ),
                      title: Text(person['name'] ?? 'بدون اسم'),
                      subtitle: Text(
                        path.isEmpty
                            ? '${person['id'] ?? ''} • بلا صورة'
                            : '${person['id'] ?? ''} • لديه صورة',
                      ),
                      onChanged: id.isEmpty
                          ? null
                          : (selected) => setState(() {
                                if (selected == true) {
                                  _selectedPeople.add(id);
                                } else {
                                  _selectedPeople.remove(id);
                                }
                              }),
                      controlAffinity: ListTileControlAffinity.leading,
                    );
                  },
                ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop =
        Platform.isWindows || Platform.isLinux || Platform.isMacOS;
    final photoCount = _people.where((person) {
      final path = person['photoPath'] ?? '';
      return path.isNotEmpty && File(path).existsSync();
    }).length;
    return EmisPageScaffold(
      appBar: EmisPageAppBar(icon: Icons.photo_camera_rounded, title: const Text('إضافة الصور جماعياً')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.lock_outline, color: Colors.green),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'اختر صورة لكل شخص أو استورد مجموعة صور دفعة واحدة. '
                      'تُحفظ الصور داخل مساحة التطبيق على هذا الجهاز فقط، '
                      'ولا يتم رفعها إلى أي خادم.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: _type,
            decoration: const InputDecoration(
              labelText: 'نوع السجلات',
              border: OutlineInputBorder(),
            ),
            items: const [
              DropdownMenuItem(value: _studentType, child: Text('الطلاب')),
              DropdownMenuItem(value: _teacherType, child: Text('المعلمون')),
              DropdownMenuItem(value: _employeeType, child: Text('الموظفون')),
            ],
            onChanged: (value) {
              if (value == null) return;
              setState(() {
                _type = value;
                _selectedPeople.clear();
                _pendingImage = null;
                _search = '';
              });
            },
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: Text('صور محفوظة: $photoCount من ${_people.length}')),
              Text('المجموعة: $_typeLabel'),
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            'حدد شخصاً واحداً أو مجموعة أشخاص لالتقاط صورة واحدة وإسنادها إليهم، أو استيراد صور متعددة بالترتيب نفسه.',
            style: TextStyle(fontFamily: 'Cairo', fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          _personList(),
          if (_pendingImage != null) ...[
            const SizedBox(height: 12),
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Image.file(_pendingImage!, height: 220, fit: BoxFit.contain),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _saving || _removingBackground ? null : _removePendingBackground,
              icon: _removingBackground
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.auto_fix_high_outlined),
              label: Text(_removingBackground ? 'جارٍ فصل الخلفية...' : 'إزالة الخلفية محلياً'),
            ),
            const Text(
              'المعالجة تقديرية وتعتمد على ألوان حواف الصورة؛ افحص النتيجة لأن الخلفيات المتشابهة مع الملابس قد تتأثر.',
              style: TextStyle(fontFamily: 'Cairo', fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              if (!isDesktop) ...[
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _saving ? null : () => _chooseSinglePhoto(camera: true),
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('التقاط صورة'),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _saving ? null : () => _chooseSinglePhoto(camera: false),
                  icon: const Icon(Icons.photo_outlined),
                  label: const Text('صورة واحدة'),
                ),
              ),
            ],
          ),
          if (_pendingImage != null) ...[
            const SizedBox(height: 8),
            FilledButton.icon(
              onPressed: _saving ? null : _saveSinglePhoto,
              icon: const Icon(Icons.save_alt),
              label: Text(_selectedRecords.length == 1
                  ? 'حفظ صورة الشخص المحدد'
                  : 'إسناد الصورة إلى ${_selectedRecords.length} أشخاص'),
            ),
          ],
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _saving ? null : _importMultiplePhotos,
            icon: const Icon(Icons.collections_outlined),
            label: const Text('استيراد صور متعددة وإسنادها للأشخاص المحددين'),
          ),
          if (_saving) ...[
            const SizedBox(height: 8),
            const LinearProgressIndicator(),
          ],
          const SizedBox(height: 8),
          Text(
            'يمكن إسناد صورة واحدة إلى جميع الأشخاص المحددين، أو استيراد صورة مستقلة لكل شخص. '
            'تُسنَد الصور حسب ترتيب قائمة الأشخاص.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }
}
