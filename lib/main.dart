import 'dart:convert';
import 'dart:io';
import 'package:excel/excel.dart' hide Border;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:intl/intl.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const AttendanceApp());
}

class AttendanceApp extends StatelessWidget {
  const AttendanceApp({super.key});

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: MaterialApp(
        title: 'سجل الحضور والموقع',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF0F4C81)),
          useMaterial3: true,
          fontFamily: 'Roboto',
        ),
        home: const EmployeeCheckInScreen(),
      ),
    );
  }
}

class AttendanceRecord {
  final String id;
  final String employeeName;
  final String dateStr;
  final String checkInTime;
  final String? checkOutTime;
  final double lateHours;
  final double earlyLeaveHours;
  final double overtimeHours;
  final double sahratHours;
  final double lat;
  final double lng;
  final bool biometricVerified;

  AttendanceRecord({
    required this.id,
    required this.employeeName,
    required this.dateStr,
    required this.checkInTime,
    this.checkOutTime,
    required this.lateHours,
    required this.earlyLeaveHours,
    required this.overtimeHours,
    required this.sahratHours,
    required this.lat,
    required this.lng,
    required this.biometricVerified,
  });

  bool get isCompleted => checkOutTime != null && checkOutTime!.isNotEmpty;
  String get statusLabel => isCompleted ? 'مكتمل' : 'لم ينصرف';
  String get mapsUrl => 'https://maps.google.com/?q=$lat,$lng';

  AttendanceRecord copyWith({
    String? checkOutTime,
    double? earlyLeaveHours,
    double? overtimeHours,
    double? sahratHours,
  }) {
    return AttendanceRecord(
      id: id,
      employeeName: employeeName,
      dateStr: dateStr,
      checkInTime: checkInTime,
      checkOutTime: checkOutTime ?? this.checkOutTime,
      lateHours: lateHours,
      earlyLeaveHours: earlyLeaveHours ?? this.earlyLeaveHours,
      overtimeHours: overtimeHours ?? this.overtimeHours,
      sahratHours: sahratHours ?? this.sahratHours,
      lat: lat,
      lng: lng,
      biometricVerified: biometricVerified,
    );
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'employeeName': employeeName,
        'dateStr': dateStr,
        'checkInTime': checkInTime,
        'checkOutTime': checkOutTime,
        'lateHours': lateHours,
        'earlyLeaveHours': earlyLeaveHours,
        'overtimeHours': overtimeHours,
        'sahratHours': sahratHours,
        'lat': lat,
        'lng': lng,
        'biometricVerified': biometricVerified,
      };

  factory AttendanceRecord.fromMap(Map<String, dynamic> map) => AttendanceRecord(
        id: map['id'] ?? '',
        employeeName: map['employeeName'] ?? '',
        dateStr: map['dateStr'] ?? '',
        checkInTime: map['checkInTime'] ?? '',
        checkOutTime: map['checkOutTime'],
        lateHours: (map['lateHours'] ?? 0).toDouble(),
        earlyLeaveHours: (map['earlyLeaveHours'] ?? 0).toDouble(),
        overtimeHours: (map['overtimeHours'] ?? 0).toDouble(),
        sahratHours: (map['sahratHours'] ?? 0).toDouble(),
        lat: (map['lat'] ?? 0).toDouble(),
        lng: (map['lng'] ?? 0).toDouble(),
        biometricVerified: map['biometricVerified'] ?? false,
      );
}

class ShiftCalculator {
  // وردية صباحية واحدة: 09:00 ص إلى 05:00 م، فترة سماح حتى 09:15 ص
  static double calculateLateHours(DateTime checkIn) {
    final graceEnd = DateTime(checkIn.year, checkIn.month, checkIn.day, 9, 15);
    final shiftStart = DateTime(checkIn.year, checkIn.month, checkIn.day, 9, 0);
    if (checkIn.isAfter(graceEnd)) {
      final mins = checkIn.difference(shiftStart).inMinutes;
      return double.parse((mins / 60.0).toStringAsFixed(2));
    }
    return 0.0;
  }

  static double calculateEarlyLeaveHours(DateTime checkOut) {
    final shiftEnd = DateTime(checkOut.year, checkOut.month, checkOut.day, 17, 0);
    if (checkOut.isBefore(shiftEnd)) {
      final mins = shiftEnd.difference(checkOut).inMinutes;
      return double.parse((mins / 60.0).toStringAsFixed(2));
    }
    return 0.0;
  }

  static double calculateOvertimeHours(DateTime checkOut) {
    final shiftEnd = DateTime(checkOut.year, checkOut.month, checkOut.day, 17, 0);
    final sahraStart = DateTime(checkOut.year, checkOut.month, checkOut.day, 21, 0);
    if (checkOut.isAfter(shiftEnd)) {
      final effectiveEnd = checkOut.isAfter(sahraStart) ? sahraStart : checkOut;
      final mins = effectiveEnd.difference(shiftEnd).inMinutes;
      if (mins > 0) {
        return double.parse((mins / 60.0).toStringAsFixed(2));
      }
    }
    return 0.0;
  }

  // السهرات من 09:00 مساءً (21:00) فما بعد بصيغة عشرية (0.00)
  static double calculateSahratHours(DateTime checkOut) {
    final sahraStart = DateTime(checkOut.year, checkOut.month, checkOut.day, 21, 0);
    if (checkOut.isAfter(sahraStart)) {
      final mins = checkOut.difference(sahraStart).inMinutes;
      return double.parse((mins / 60.0).toStringAsFixed(2));
    }
    return 0.0;
  }
}

class EmployeeCheckInScreen extends StatefulWidget {
  const EmployeeCheckInScreen({super.key});

  @override
  State<EmployeeCheckInScreen> createState() => _EmployeeCheckInScreenState();
}

class _EmployeeCheckInScreenState extends State<EmployeeCheckInScreen> {
  static const String _kEmployeesKey = 'admin_employees_v1';
  static const String _kRecordsKey = 'admin_records_v1';
  static const String _kAdminPinKey = 'admin_pin_v1';
  static const String _kCustomPathKey = 'admin_custom_path_v1';

  final LocalAuthentication _auth = LocalAuthentication();

  List<String> _employees = [];
  List<AttendanceRecord> _records = [];
  String _adminPin = '852852';
  String? _customExportPath;
  String? _selectedEmployee;
  String? _sentConfirmation;
  bool _isBusy = false;

  @override
  void initState() {
    super.initState();
    _loadState();
  }

  Future<void> _loadState() async {
    final prefs = await SharedPreferences.getInstance();
    final savedEmp = prefs.getStringList(_kEmployeesKey);
    final savedRec = prefs.getString(_kRecordsKey);
    final savedPin = prefs.getString(_kAdminPinKey);
    final savedPath = prefs.getString(_kCustomPathKey);

    setState(() {
      _employees = savedEmp ?? [];
      if (_selectedEmployee == null || !_employees.contains(_selectedEmployee)) {
        _selectedEmployee = _employees.isNotEmpty ? _employees.first : null;
      }
      _adminPin = (savedPin != null && savedPin.isNotEmpty) ? savedPin : '852852';
      _customExportPath = savedPath;

      if (savedRec != null && savedRec.isNotEmpty) {
        final List<dynamic> decoded = jsonDecode(savedRec);
        _records = decoded.map((e) => AttendanceRecord.fromMap(e)).toList();
      }
    });
  }

  Future<void> _saveEmployees() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_kEmployeesKey, _employees);
  }

  Future<void> _saveRecords() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kRecordsKey, jsonEncode(_records.map((e) => e.toMap()).toList()));
  }

  Future<void> _saveAdminPin(String newPin) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kAdminPinKey, newPin);
    setState(() => _adminPin = newPin);
  }

  Future<void> _saveCustomPath(String path) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kCustomPathKey, path);
    setState(() => _customExportPath = path);
  }

  Future<bool> _verifyBiometric() async {
    try {
      final canCheck = await _auth.canCheckBiometrics;
      final isSupported = await _auth.isDeviceSupported();
      if (!canCheck && !isSupported) {
        return true;
      }
      return await _auth.authenticate(
        localizedReason: 'تأكيد البصمة لإرسال الحضور أو الانصراف',
        options: const AuthenticationOptions(
          biometricOnly: true,
          stickyAuth: true,
        ),
      );
    } catch (_) {
      return false;
    }
  }

  Future<Position?> _getLiveLocation() async {
    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      _showSnack('يرجى تفعيل خدمة الموقع GPS أولًا');
      return null;
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied ||
        permission == LocationPermission.deniedForever) {
      _showSnack('مطلوب السماح بالوصول إلى الموقع المباشر');
      return null;
    }
    return Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
  }

  Future<void> _handleCheckIn() async {
    if (_employees.isEmpty || _selectedEmployee == null) {
      _showSnack('لا توجد أسماء مضافة بعد');
      return;
    }

    setState(() => _isBusy = true);
    try {
      final bioOk = await _verifyBiometric();
      if (!bioOk) {
        _showSnack('فشل التحقق بالبصمة');
        return;
      }

      final pos = await _getLiveLocation();
      if (pos == null) return;

      final now = DateTime.now();
      final dateStr = DateFormat('yyyy-MM-dd').format(now);
      final timeStr = DateFormat('hh:mm a').format(now);
      final lateHrs = ShiftCalculator.calculateLateHours(now);

      final record = AttendanceRecord(
        id: now.millisecondsSinceEpoch.toString(),
        employeeName: _selectedEmployee!,
        dateStr: dateStr,
        checkInTime: timeStr,
        lateHours: lateHrs,
        earlyLeaveHours: 0.0,
        overtimeHours: 0.0,
        sahratHours: 0.0,
        lat: pos.latitude,
        lng: pos.longitude,
        biometricVerified: true,
      );

      setState(() {
        _records.insert(0, record);
        _sentConfirmation = 'تم إرسال بصمة وموقع $_selectedEmployee ($timeStr)';
      });
      await _saveRecords();
      _showSnack('تم إرسال الحضور والموقع المباشر');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _handleCheckOut() async {
    if (_selectedEmployee == null) {
      _showSnack('اختر اسمك من القائمة');
      return;
    }

    final idx = _records.indexWhere(
      (r) => r.employeeName == _selectedEmployee && !r.isCompleted,
    );
    if (idx == -1) {
      _showSnack('لا يوجد حضور مسجل حاليًا');
      return;
    }

    setState(() => _isBusy = true);
    try {
      final bioOk = await _verifyBiometric();
      if (!bioOk) {
        _showSnack('فشل التحقق بالبصمة');
        return;
      }

      final pos = await _getLiveLocation();
      if (pos == null) return;

      final now = DateTime.now();
      final timeStr = DateFormat('hh:mm a').format(now);
      final early = ShiftCalculator.calculateEarlyLeaveHours(now);
      final ot = ShiftCalculator.calculateOvertimeHours(now);
      final sahra = ShiftCalculator.calculateSahratHours(now);

      setState(() {
        _records[idx] = _records[idx].copyWith(
          checkOutTime: timeStr,
          earlyLeaveHours: early,
          overtimeHours: ot,
          sahratHours: sahra,
        );
        _sentConfirmation = 'تم إرسال انصراف وموقع $_selectedEmployee ($timeStr)';
      });
      await _saveRecords();
      _showSnack('تم إرسال الانصراف والموقع المباشر');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<String> _exportExcelToAdminStorage() async {
    final excel = Excel.createExcel();
    const sheetName = 'سجل الحضور';
    final sheet = excel[sheetName];
    if (excel.tables.containsKey('Sheet1')) {
      excel.delete('Sheet1');
    }

    final headers = [
      'الموظف',
      'التاريخ',
      'وقت الحضور',
      'وقت الانصراف',
      'الحالة',
      'تأخير (ساعة)',
      'انصراف مبكر (ساعة)',
      'إضافي (ساعة)',
      'سهرات (ساعة)',
      'رابط الموقع المباشر',
    ];

    sheet.appendRow(headers.map((h) => TextCellValue(h)).toList());

    double totalLate = 0;
    double totalEarly = 0;
    double totalOt = 0;
    double totalSahra = 0;

    for (final r in _records) {
      totalLate += r.lateHours;
      totalEarly += r.earlyLeaveHours;
      totalOt += r.overtimeHours;
      totalSahra += r.sahratHours;

      sheet.appendRow([
        TextCellValue(r.employeeName),
        TextCellValue(r.dateStr),
        TextCellValue(r.checkInTime),
        TextCellValue(r.checkOutTime ?? '-'),
        TextCellValue(r.statusLabel),
        DoubleCellValue(double.parse(r.lateHours.toStringAsFixed(2))),
        DoubleCellValue(double.parse(r.earlyLeaveHours.toStringAsFixed(2))),
        DoubleCellValue(double.parse(r.overtimeHours.toStringAsFixed(2))),
        DoubleCellValue(double.parse(r.sahratHours.toStringAsFixed(2))),
        TextCellValue(r.mapsUrl),
      ]);
    }

    sheet.appendRow([
      TextCellValue('الإجمالي'),
      TextCellValue(''),
      TextCellValue(''),
      TextCellValue(''),
      TextCellValue('عدد السجلات: ${_records.length}'),
      DoubleCellValue(double.parse(totalLate.toStringAsFixed(2))),
      DoubleCellValue(double.parse(totalEarly.toStringAsFixed(2))),
      DoubleCellValue(double.parse(totalOt.toStringAsFixed(2))),
      DoubleCellValue(double.parse(totalSahra.toStringAsFixed(2))),
      TextCellValue(''),
    ]);

    for (var col = 0; col < headers.length; col++) {
      sheet.setColumnWidth(col, 22);
    }

    final bytes = excel.encode();
    if (bytes == null) {
      throw Exception('تعذر إنشاء ملف Excel');
    }

    Directory targetDir;
    if (_customExportPath != null && _customExportPath!.trim().isNotEmpty) {
      targetDir = Directory(_customExportPath!.trim());
      if (!await targetDir.exists()) {
        await targetDir.create(recursive: true);
      }
    } else {
      targetDir = await getApplicationDocumentsDirectory();
    }

    final fileName = 'attendance_${DateFormat('yyyyMMdd_HHmm').format(DateTime.now())}.xlsx';
    final file = File('${targetDir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  Future<void> _openAdminPanel() async {
    final pinController = TextEditingController();
    final isAuthorized = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('دخول الإدارة'),
          content: TextField(
            controller: pinController,
            keyboardType: TextInputType.number,
            obscureText: true,
            maxLength: 8,
            decoration: const InputDecoration(
              labelText: 'رمز PIN الإداري',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, pinController.text.trim() == _adminPin),
              child: const Text('دخول'),
            ),
          ],
        ),
      ),
    );

    if (isAuthorized == true && mounted) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => AdminPanelScreen(
            employees: List<String>.from(_employees),
            records: List<AttendanceRecord>.from(_records),
            currentPin: _adminPin,
            currentPath: _customExportPath ?? '',
            onAddEmployee: (name) async {
              if (!_employees.contains(name)) {
                setState(() {
                  _employees.add(name);
                  _selectedEmployee ??= name;
                });
                await _saveEmployees();
              }
            },
            onRemoveEmployee: (name) async {
              setState(() {
                _employees.remove(name);
                if (_selectedEmployee == name) {
                  _selectedEmployee = _employees.isNotEmpty ? _employees.first : null;
                }
              });
              await _saveEmployees();
            },
            onChangePin: _saveAdminPin,
            onChangePath: _saveCustomPath,
            onExportExcel: _exportExcelToAdminStorage,
          ),
        ),
      );
      await _loadState();
    } else if (isAuthorized == false) {
      _showSnack('رمز PIN غير صحيح');
    }
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('سجل الحضور والموقع'),
        actions: [
          IconButton(
            tooltip: 'الإدارة',
            icon: const Icon(Icons.lock),
            onPressed: _openAdminPanel,
          ),
        ],
      ),
      body: _isBusy
          ? const Center(child: CircularProgressIndicator())
          : Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text(
                    'تسجيل الحضور والانصراف',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'بصمة + موقع مباشر فقط',
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  DropdownButtonFormField<String>(
                    value: _employees.contains(_selectedEmployee) ? _selectedEmployee : null,
                    hint: const Text('اختر اسمك'),
                    decoration: const InputDecoration(
                      labelText: 'الاسم',
                      border: OutlineInputBorder(),
                    ),
                    items: _employees
                        .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                        .toList(),
                    onChanged: (val) => setState(() => _selectedEmployee = val),
                  ),
                  const SizedBox(height: 20),
                  ElevatedButton.icon(
                    onPressed: _handleCheckIn,
                    icon: const Icon(Icons.fingerprint),
                    label: const Text('تسجيل حضور'),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: _handleCheckOut,
                    icon: const Icon(Icons.my_location),
                    label: const Text('تسجيل انصراف'),
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 16),
                    ),
                  ),
                  if (_sentConfirmation != null) ...[
                    const SizedBox(height: 24),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _sentConfirmation!,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
    );
  }
}

class AdminPanelScreen extends StatefulWidget {
  final List<String> employees;
  final List<AttendanceRecord> records;
  final String currentPin;
  final String currentPath;
  final Future<void> Function(String) onAddEmployee;
  final Future<void> Function(String) onRemoveEmployee;
  final Future<void> Function(String) onChangePin;
  final Future<void> Function(String) onChangePath;
  final Future<String> Function() onExportExcel;

  const AdminPanelScreen({
    super.key,
    required this.employees,
    required this.records,
    required this.currentPin,
    required this.currentPath,
    required this.onAddEmployee,
    required this.onRemoveEmployee,
    required this.onChangePin,
    required this.onChangePath,
    required this.onExportExcel,
  });

  @override
  State<AdminPanelScreen> createState() => _AdminPanelScreenState();
}

class _AdminPanelScreenState extends State<AdminPanelScreen> {
  late List<String> _empList;
  late TextEditingController _pinCtrl;
  late TextEditingController _pathCtrl;
  final TextEditingController _newEmpCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _empList = List<String>.from(widget.employees);
    _pinCtrl = TextEditingController(text: widget.currentPin);
    _pathCtrl = TextEditingController(text: widget.currentPath);
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('لوحة الإدارة')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ElevatedButton.icon(
              onPressed: () async {
                try {
                  final savedPath = await widget.onExportExcel();
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('تم تصدير Excel: $savedPath')),
                  );
                } catch (e) {
                  if (!context.mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('خطأ التصدير: $e')),
                  );
                }
              },
              icon: const Icon(Icons.download),
              label: const Text('تصدير تقرير Excel (.xlsx)'),
              style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 14)),
            ),
            const SizedBox(height: 20),
            const Text('إضافة وحذف الموظفين', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _newEmpCtrl,
                    decoration: const InputDecoration(
                      hintText: 'اسم الموظف',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: () async {
                    final name = _newEmpCtrl.text.trim();
                    if (name.isEmpty) return;
                    await widget.onAddEmployee(name);
                    setState(() {
                      if (!_empList.contains(name)) _empList.add(name);
                      _newEmpCtrl.clear();
                    });
                  },
                  child: const Text('إضافة'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            ..._empList.map(
              (e) => ListTile(
                title: Text(e),
                trailing: IconButton(
                  icon: const Icon(Icons.delete, color: Colors.red),
                  onPressed: () async {
                    await widget.onRemoveEmployee(e);
                    setState(() => _empList.remove(e));
                  },
                ),
              ),
            ),
            const Divider(height: 28),
            const Text('السجلات والمواقع المباشرة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            ...widget.records.map(
              (r) => Card(
                child: ListTile(
                  title: Text('${r.employeeName} (${r.dateStr}) - ${r.statusLabel}'),
                  subtitle: Text(
                    'حضور: ${r.checkInTime} | انصراف: ${r.checkOutTime ?? "-"}\n'
                    'تأخير: ${r.lateHours.toStringAsFixed(2)} | إضافي: ${r.overtimeHours.toStringAsFixed(2)} | سهرات: ${r.sahratHours.toStringAsFixed(2)}\n'
                    'الموقع: ${r.lat.toStringAsFixed(5)}, ${r.lng.toStringAsFixed(5)}',
                  ),
                  trailing: IconButton(
                    icon: const Icon(Icons.copy),
                    tooltip: 'نسخ رابط الخريطة',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: r.mapsUrl));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('تم نسخ رابط الموقع')),
                      );
                    },
                  ),
                ),
              ),
            ),
            const Divider(height: 28),
            const Text('تغيير رمز PIN الإداري', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            TextField(
              controller: _pinCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(border: OutlineInputBorder()),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: () async {
                final newPin = _pinCtrl.text.trim();
                if (newPin.length < 4) return;
                await widget.onChangePin(newPin);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('تم حفظ الرمز')),
                );
              },
              child: const Text('حفظ الرمز'),
            ),
            const Divider(height: 28),
            const Text('مسار حفظ التقرير', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            TextField(
              controller: _pathCtrl,
              decoration: const InputDecoration(
                hintText: '/storage/emulated/0/Download',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              onPressed: () async {
                await widget.onChangePath(_pathCtrl.text.trim());
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('تم حفظ المسار')),
                );
              },
              child: const Text('حفظ المسار'),
            ),
          ],
        ),
      ),
    );
  }
}
