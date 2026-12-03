import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:supabase_flutter/supabase_flutter.dart'; 

enum UserRole { admin, attendee, staff, organizer }

class UserModel {
  final String id;
  final String? username;
  final UserRole role;
  final String email;

  const UserModel({
    required this.id,
    required this.username,
    required this.role,
    required this.email,
  });

  factory UserModel.fromJson(Map<String, dynamic> json) {
    return UserModel(
      id: '${json['id'] ?? ''}',
      username: json['full_name']?.toString(),
      role: UserRole.values.firstWhere(
        (e) => e.name == json['role']?.toString(),
        orElse: () => UserRole.attendee,
      ),
      email: (json['email'] ?? '').toString(),
    );
  }
}

class AuthProvider extends ChangeNotifier {
  UserModel? _currentUser;
  bool _isLoading = false;

  UserModel? get currentUser => _currentUser;
  bool get isLoading => _isLoading;

  void setLoading(bool loading) {
    _isLoading = loading;
    notifyListeners();
  }

  static const String defaultStaffName = 'Staff';

  String resolveDisplayNameForRole(String inputName, UserRole role) {
    if (role == UserRole.staff) {
      return defaultStaffName;
    }
    final cleaned = inputName.trim();
    return cleaned.isEmpty ? 'Người dùng' : cleaned;
  }

  Future<void> updateDisplayName(String newName) async {
    final user = _currentUser;
    if (user == null) return;

    if (user.role == UserRole.staff) {
      throw Exception('Tài khoản Staff sử dụng tên mặc định và không thể tự đổi tên.');
    }

    final cleaned = newName.trim();
    if (cleaned.isEmpty) {
      throw Exception('Tên hiển thị không được để trống.');
    }

    setLoading(true);
    try {
      final client = Supabase.instance.client;
      final authUser = client.auth.currentUser;

      await client.auth.updateUser(
        UserAttributes(data: {'full_name': cleaned}),
      );

      if (user.role == UserRole.attendee) {
        if (user.email.isNotEmpty) {
          await client
              .from('attendees')
              .update({'fullname': cleaned})
              .ilike('email', user.email);
        }
      } else {
        if (authUser != null) {
          await client
              .from('system_users')
              .update({'full_name': cleaned})
              .eq('id', authUser.id);
        } else if (user.email.isNotEmpty) {
          await client
              .from('system_users')
              .update({'full_name': cleaned})
              .ilike('email', user.email);
        }
      }

      _currentUser = UserModel(
        id: user.id,
        username: cleaned,
        role: user.role,
        email: user.email,
      );
      notifyListeners();
    } finally {
      setLoading(false);
    }
  }

  Future<bool> login(String email, String password) async {
    setLoading(true);
    try {
      final AuthResponse res =
          await Supabase.instance.client.auth.signInWithPassword(
        email: email.trim(),
        password: password,
      );

      if (res.user != null) {
        final userData = await Supabase.instance.client
            .from('system_users')
            .select()
            .eq('email', email.trim())
            .maybeSingle();

        _currentUser = UserModel(
          id: userData != null ? userData['id'].toString() : res.user!.id,
          username: userData != null
              ? userData['full_name']?.toString()
              : 'Chịuuu',
          role: UserRole.values.firstWhere(
            (e) =>
                e.name ==
                (userData != null ? userData['role']?.toString() : 'attendee'),
            orElse: () => UserRole.attendee,
          ),
          email: (res.user!.email ?? email).trim(),
        );
        debugPrint('userData: $userData | role: ${_currentUser?.role}');
      }

      setLoading(false);
      notifyListeners();
      return _currentUser != null;
    } catch (e) {
      setLoading(false);
      rethrow;
    }
  }

  Future<bool> register(
    String username,
    String email,
    String password, {
      UserRole role = UserRole.attendee,
    }) async {
    setLoading(true);
    try {
      final cleanEmail = email.trim();
      final cleanUsername = username.trim();

      final AuthResponse res =
          await Supabase.instance.client.auth.signUp(
        email: cleanEmail,
        password: password,
        data: {
          'full_name': cleanUsername,
          'role': role.name,
        },
      );

      if (res.user != null) {
        final userData = await Supabase.instance.client
            .from('system_users')
            .select()
            .ilike('email', cleanEmail)
            .maybeSingle();

        final resolvedRole = UserRole.values.firstWhere(
          (e) =>
              e.name ==
              (userData != null ? userData['role']?.toString() : role.name),
          orElse: () => role,
        );

        if (res.session != null) {
          _currentUser = UserModel(
            id: userData != null ? userData['id'].toString() : res.user!.id,
            username: userData != null
                ? (userData['full_name']?.toString() ?? cleanUsername)
                : cleanUsername,
            role: resolvedRole,
            email: (res.user!.email ?? cleanEmail).trim(),
          );
          notifyListeners();
        }
        return true;
      }

      return false;
    } catch (e) {
      rethrow;
    } finally {
      setLoading(false);
    }
  }

  Future<void> logout() async {
    try {
      await Supabase.instance.client.auth.signOut();
    } catch (_) {}
    _currentUser = null;
    notifyListeners();
  }
}

Future<void> showEditProfileNameDialog(BuildContext context) async {
  final auth = context.read<AuthProvider>();
  final currentUser = auth.currentUser;
  if (currentUser == null) return;

  final isStaff = currentUser.role == UserRole.staff;
  final initialName = isStaff
      ? AuthProvider.defaultStaffName
      : (currentUser.username ?? '');
  final controller = TextEditingController(text: initialName);
  String? errorText;
  bool isSaving = false;

  await showDialog<void>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text('Đổi tên hiển thị'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isStaff)
                  const Text(
                    'Tài khoản Staff đang dùng tên mặc định "Staff" để hiển thị trên màn hình.',
                    style: TextStyle(fontSize: 13),
                  )
                else ...[
                  TextField(
                    controller: controller,
                    autofocus: true,
                    maxLength: 50,
                    decoration: InputDecoration(
                      labelText: 'Tên / Username hiển thị',
                      errorText: errorText,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(dialogContext),
                child: Text(isStaff ? 'Đóng' : 'Hủy'),
              ),
              if (!isStaff)
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final nextName = controller.text.trim();
                          if (nextName.isEmpty) {
                            setDialogState(() {
                              errorText = 'Vui lòng nhập tên hiển thị';
                            });
                            return;
                          }
                          setDialogState(() {
                            isSaving = true;
                            errorText = null;
                          });
                          try {
                            await auth.updateDisplayName(nextName);
                            if (!dialogContext.mounted) return;
                            Navigator.pop(dialogContext);
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Đã cập nhật tên hiển thị'),
                              ),
                            );
                          } catch (e) {
                            setDialogState(() {
                              isSaving = false;
                              errorText = 'Không thể đổi tên: $e';
                            });
                          }
                        },
                  child: const Text('Lưu'),
                ),
            ],
          );
        },
      );
    },
  );
}

class AdminDashboard extends StatefulWidget {
  final int totalEvents;
  final int totalAttendees;
  final int todayCheckins;
  final bool isLoading;

  const AdminDashboard({
    super.key,
    this.totalEvents = 0,
    this.totalAttendees = 0,
    this.todayCheckins = 0,
    this.isLoading = false,
  });

  @override
  State<AdminDashboard> createState() => _AdminDashboardState();
}

class _AdminDashboardState extends State<AdminDashboard> {
  final SupabaseClient _supabase = Supabase.instance.client;
  final TextEditingController _searchController = TextEditingController();

  bool _isLoadingData = true;
  bool _isSearchingAttendee = false;
  String _searchQuery = '';
  String? _loadError;

  List<dynamic> _events = [];
  List<dynamic> _attendees = [];
  List<dynamic> _checkinRecords = [];
  List<dynamic> _systemUsers = [];
  List<dynamic> _eventStaffs = [];

  @override
  void initState() {
    super.initState();
    _loadAdminData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadAdminData() async {
    setState(() {
      _isLoadingData = true;
      _loadError = null;
    });

    try {
      final results = await Future.wait([
        _supabase.from('events').select().order('id', ascending: false),
        _supabase.from('attendees').select().order('id', ascending: false),
        _supabase
            .from('checkin_records')
            .select()
            .order('checked_in_at', ascending: false),
        _supabase.from('system_users').select().order('full_name'),
        _supabase.from('event_staffs').select(),
      ]);

      if (!mounted) return;
      setState(() {
        _events = List<dynamic>.from(results[0]);
        _attendees = List<dynamic>.from(results[1]);
        _checkinRecords = List<dynamic>.from(results[2]);
        _systemUsers = List<dynamic>.from(results[3]);
        _eventStaffs = List<dynamic>.from(results[4]);
        _isLoadingData = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingData = false;
        _loadError = 'Không tải được dữ liệu quản trị: $e';
      });
    }
  }

  int get _todayCheckinCount {
    if (_checkinRecords.isEmpty) return widget.todayCheckins;
    final now = DateTime.now();
    return _checkinRecords.where((row) {
      final raw = row['checked_in_at']?.toString();
      if (raw == null || raw.isEmpty) return false;
      final parsed = DateTime.tryParse(raw)?.toLocal();
      if (parsed == null) return false;
      return parsed.year == now.year &&
          parsed.month == now.month &&
          parsed.day == now.day;
    }).length;
  }

  String _eventNameById(dynamic eventId) {
    final key = '${eventId ?? ''}';
    for (final e in _events) {
      if ('${e['id']}' == key) {
        return (e['title'] ?? e['name'] ?? 'Sự kiện #$key').toString();
      }
    }
    return 'Sự kiện #$key';
  }

  bool _isAttendeeCheckedIn(dynamic attendeeId) {
    final key = '${attendeeId ?? ''}';
    return _checkinRecords.any((c) => '${c['attendees_id']}' == key);
  }

  Future<void> _updateUserRole(String userId, String newRole) async {
    try {
      await _supabase
          .from('system_users')
          .update({'role': newRole}).eq('id', userId);
      await _loadAdminData();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Đã cập nhật vai trò thành "$newRole"')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Lỗi cập nhật vai trò: $e')),
      );
    }
  }

  Future<void> _openAddSystemUserDialog() async {
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    String selectedRole = 'staff';
    bool isSaving = false;
    String? dialogError;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Thêm tài khoản hệ thống'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (dialogError != null) ...[
                      Text(
                        dialogError!,
                        style: const TextStyle(color: Colors.red, fontSize: 13),
                      ),
                      const SizedBox(height: 8),
                    ],
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Họ và tên',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: emailCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Email đăng nhập',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      value: selectedRole,
                      decoration: const InputDecoration(
                        labelText: 'Vai trò',
                        border: OutlineInputBorder(),
                      ),
                      items: const [
                        DropdownMenuItem(value: 'staff', child: Text('staff')),
                        DropdownMenuItem(
                            value: 'organizer', child: Text('organizer')),
                        DropdownMenuItem(value: 'admin', child: Text('admin')),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setDialogState(() => selectedRole = val);
                        }
                      },
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed:
                      isSaving ? null : () => Navigator.pop(dialogContext),
                  child: const Text('Hủy'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final fullName = nameCtrl.text.trim();
                          final email = emailCtrl.text.trim();
                          if (fullName.isEmpty || email.isEmpty) {
                            setDialogState(() {
                              dialogError = 'Vui lòng nhập đủ họ tên và email';
                            });
                            return;
                          }
                          setDialogState(() {
                            isSaving = true;
                            dialogError = null;
                          });
                          try {
                            await _supabase.from('system_users').insert({
                              'full_name': fullName,
                              'email': email,
                              'role': selectedRole,
                            });
                            if (!dialogContext.mounted) return;
                            Navigator.pop(dialogContext);
                            await _loadAdminData();
                          } catch (e) {
                            setDialogState(() {
                              isSaving = false;
                              dialogError = 'Không thêm được tài khoản: $e';
                            });
                          }
                        },
                  child: const Text('Lưu'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _openAssignStaffDialog() async {
    final staffList =
        _systemUsers.where((u) => '${u['role']}' == 'staff').toList();
    if (_events.isEmpty || staffList.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cần có ít nhất 1 sự kiện và 1 tài khoản staff'),
        ),
      );
      return;
    }

    dynamic selectedEventId = _events.first['id'];
    String selectedStaffId = '${staffList.first['id']}';
    bool isSaving = false;

    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Phân công Staff vào sự kiện'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<dynamic>(
                    value: selectedEventId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Sự kiện',
                      border: OutlineInputBorder(),
                    ),
                    items: _events.map((e) {
                      final title =
                          (e['title'] ?? e['name'] ?? 'Sự kiện #${e['id']}')
                              .toString();
                      return DropdownMenuItem<dynamic>(
                        value: e['id'],
                        child: Text('[#${e['id']}] $title',
                            overflow: TextOverflow.ellipsis),
                      );
                    }).toList(),
                    onChanged: (val) =>
                        setDialogState(() => selectedEventId = val),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    value: selectedStaffId,
                    isExpanded: true,
                    decoration: const InputDecoration(
                      labelText: 'Tài khoản Staff',
                      border: OutlineInputBorder(),
                    ),
                    items: staffList.map((s) {
                      return DropdownMenuItem<String>(
                        value: '${s['id']}',
                        child: Text(
                          '${s['full_name'] ?? ''} (${s['email'] ?? ''})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      );
                    }).toList(),
                    onChanged: (val) {
                      if (val != null) {
                        setDialogState(() => selectedStaffId = val);
                      }
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed:
                      isSaving ? null : () => Navigator.pop(dialogContext),
                  child: const Text('Hủy'),
                ),
                FilledButton(
                  onPressed: isSaving
                      ? null
                      : () async {
                          final exists = _eventStaffs.any((row) =>
                              '${row['event_id']}' == '$selectedEventId' &&
                              '${row['staff_id']}' == selectedStaffId);
                          if (exists) {
                            Navigator.pop(dialogContext);
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              const SnackBar(
                                  content: Text(
                                      'Staff này đã được gán cho sự kiện rồi')),
                            );
                            return;
                          }
                          setDialogState(() => isSaving = true);
                          try {
                            await _supabase.from('event_staffs').insert({
                              'event_id': selectedEventId,
                              'staff_id': selectedStaffId,
                            });
                            if (!dialogContext.mounted) return;
                            Navigator.pop(dialogContext);
                            await _loadAdminData();
                          } catch (e) {
                            setDialogState(() => isSaving = false);
                            if (!mounted) return;
                            ScaffoldMessenger.of(this.context).showSnackBar(
                              SnackBar(
                                  content: Text('Lỗi phân công staff: $e')),
                            );
                          }
                        },
                  child: const Text('Phân công'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _removeEventStaff(Map<String, dynamic> assignment) async {
    try {
      if (assignment['id'] != null) {
        await _supabase
            .from('event_staffs')
            .delete()
            .eq('id', assignment['id']);
      } else {
        await _supabase
            .from('event_staffs')
            .delete()
            .eq('event_id', assignment['event_id'])
            .eq('staff_id', assignment['staff_id']);
      }
      await _loadAdminData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Không gỡ được phân công: $e')),
      );
    }
  }

  Widget _buildStatCard(String label, int value, Color color, IconData icon) {
    return Expanded(
      child: Card(
        elevation: 1,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
          child: Column(
            children: [
              Icon(icon, color: color, size: 22),
              const SizedBox(height: 6),
              Text(
                '$value',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: color,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                label,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading || _isLoadingData) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final displayTotalEvents =
        _events.isNotEmpty ? _events.length : widget.totalEvents;
    final displayTotalAttendees =
        _attendees.isNotEmpty ? _attendees.length : widget.totalAttendees;
    final displayTodayCheckins = _todayCheckinCount;

    final query = _searchQuery.trim().toLowerCase();

    final filteredEvents = _events.where((e) {
      if (query.isEmpty) return true;
      final title =
          (e['title'] ?? e['name'] ?? '').toString().toLowerCase();
      final id = '${e['id'] ?? ''}'.toLowerCase();
      final status = (e['status'] ?? '').toString().toLowerCase();
      return title.contains(query) ||
          id.contains(query) ||
          status.contains(query);
    }).toList();

    final filteredAttendees = _attendees.where((a) {
      if (query.isEmpty) return true;
      final name = (a['fullname'] ?? a['full_name'] ?? '')
          .toString()
          .toLowerCase();
      final email = (a['email'] ?? '').toString().toLowerCase();
      final eventName = _eventNameById(a['event_id']).toLowerCase();
      return name.contains(query) ||
          email.contains(query) ||
          eventName.contains(query);
    }).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Admin - System Overview'),
        actions: [
          IconButton(
            tooltip: 'Làm mới dữ liệu',
            icon: const Icon(Icons.refresh),
            onPressed: _loadAdminData,
          ),
          IconButton(
            tooltip: 'Đăng xuất',
            icon: const Icon(Icons.logout),
            onPressed: () => context.read<AuthProvider>().logout(),
          ),
          IconButton(
          tooltip: 'Đổi tên',
          icon: const Icon(Icons.edit),
          onPressed: () => showEditProfileNameDialog(context),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _loadAdminData,
        child: ListView(
          padding: const EdgeInsets.all(16.0),
          children: [
            if (_loadError != null) ...[
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.red.shade200),
                ),
                child: Text(
                  _loadError!,
                  style: TextStyle(color: Colors.red.shade800),
                ),
              ),
            ],
            Row(
              children: [
                _buildStatCard(
                  'Total Events',
                  displayTotalEvents,
                  Colors.indigo,
                  Icons.event,
                ),
                const SizedBox(width: 8),
                _buildStatCard(
                  'Total Attendees',
                  displayTotalAttendees,
                  Colors.teal,
                  Icons.people,
                ),
                const SizedBox(width: 8),
                _buildStatCard(
                  'Today Check-ins',
                  displayTodayCheckins,
                  Colors.green,
                  Icons.check_circle,
                ),
              ],
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _searchController,
              onChanged: (value) => setState(() => _searchQuery = value),
              decoration: InputDecoration(
                hintText: _isSearchingAttendee
                    ? 'Tìm kiếm người tham dự (tên, email, sự kiện)...'
                    : 'Tìm kiếm sự kiện (tên, ID, trạng thái)...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_searchQuery.isNotEmpty)
                      IconButton(
                        tooltip: 'Xóa tìm kiếm',
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      ),
                    IconButton(
                      tooltip: _isSearchingAttendee
                          ? 'Đang tìm người tham dự (bấm để chuyển sang sự kiện)'
                          : 'Đang tìm sự kiện (bấm để chuyển sang người tham dự)',
                      onPressed: () {
                        setState(() {
                          _isSearchingAttendee = !_isSearchingAttendee;
                        });
                      },
                      icon: Icon(
                        _isSearchingAttendee ? Icons.person : Icons.event,
                      ),
                    ),
                  ],
                ),
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Text(
              _isSearchingAttendee
                  ? 'Danh sách người tham dự (${filteredAttendees.length})'
                  : 'Danh sách sự kiện (${filteredEvents.length})',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
            ),
            const SizedBox(height: 8),
            if (!_isSearchingAttendee)
              if (filteredEvents.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: Text('Không có sự kiện nào phù hợp')),
                )
              else
                ...filteredEvents.map((e) {
                  final title =
                      (e['title'] ?? e['name'] ?? 'Sự kiện #${e['id']}')
                          .toString();
                  final status = (e['status'] ?? 'unknown').toString();
                  final checkedCount = _checkinRecords
                      .where((c) => '${c['event_id']}' == '${e['id']}')
                      .length;
                  final totalTicketCount = _attendees
                      .where((a) => '${a['event_id']}' == '${e['id']}')
                      .length;
                  return Card(
                    child: ListTile(
                      leading: CircleAvatar(child: Text('${e['id']}')),
                      title: Text(title),
                      subtitle: Text(
                        'Trạng thái: $status • Check-in: $checkedCount/$totalTicketCount',
                      ),
                    ),
                  );
                })
            else if (filteredAttendees.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child:
                    Center(child: Text('Không tìm thấy người tham dự nào')),
              )
            else
              ...filteredAttendees.map((a) {
                final fullName =
                    (a['fullname'] ?? a['full_name'] ?? 'Chưa có tên')
                        .toString();
                final email = (a['email'] ?? '').toString();
                final checkedIn = _isAttendeeCheckedIn(a['id']);
                return Card(
                  child: ListTile(
                    title: Text(fullName),
                    subtitle:
                        Text('$email • ${_eventNameById(a['event_id'])}'),
                    trailing: Chip(
                      label: Text(
                        checkedIn ? 'Đã check-in' : 'Chưa check-in',
                        style: TextStyle(
                          fontSize: 12,
                          color: checkedIn
                              ? Colors.green.shade900
                              : Colors.orange.shade900,
                        ),
                      ),
                      backgroundColor: checkedIn
                          ? Colors.green.shade100
                          : Colors.orange.shade100,
                    ),
                  ),
                );
              }),
            const Divider(height: 32),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Tài khoản hệ thống (${_systemUsers.length})',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 15),
                ),
                TextButton.icon(
                  onPressed: _openAddSystemUserDialog,
                  icon: const Icon(Icons.person_add, size: 18),
                  label: const Text('Thêm user'),
                ),
              ],
            ),
            ..._systemUsers.map((u) {
              final userId = '${u['id']}';
              final currentRole = '${u['role'] ?? 'staff'}';
              const validRoles = ['admin', 'organizer', 'staff'];
              final dropdownRole =
                  validRoles.contains(currentRole) ? currentRole : 'staff';
              return Card(
                child: ListTile(
                  title: Text((u['full_name'] ?? 'Chưa đặt tên').toString()),
                  subtitle: Text((u['email'] ?? '').toString()),
                  trailing: DropdownButton<String>(
                    value: dropdownRole,
                    underline: const SizedBox.shrink(),
                    items: validRoles
                        .map((r) => DropdownMenuItem(value: r, child: Text(r)))
                        .toList(),
                    onChanged: (newRole) {
                      if (newRole != null && newRole != currentRole) {
                        _updateUserRole(userId, newRole);
                      }
                    },
                  ),
                ),
              );
            }),
            const Divider(height: 32),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Phân công Staff sự kiện (${_eventStaffs.length})',
                  style: const TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 15),
                ),
                TextButton.icon(
                  onPressed: _openAssignStaffDialog,
                  icon: const Icon(Icons.assignment_ind, size: 18),
                  label: const Text('Gán staff'),
                ),
              ],
            ),
            if (_eventStaffs.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: Text('Chưa có phân công staff nào'),
              )
            else
              ..._eventStaffs.map((row) {
                final staff = _systemUsers.firstWhere(
                  (u) => '${u['id']}' == '${row['staff_id']}',
                  orElse: () => {'full_name': 'Staff #${row['staff_id']}'},
                );
                return Card(
                  child: ListTile(
                    leading: const Icon(Icons.badge),
                    title: Text(_eventNameById(row['event_id'])),
                    subtitle: Text(
                      'Staff: ${staff['full_name'] ?? ''} (${staff['email'] ?? row['staff_id']})',
                    ),
                    trailing: IconButton(
                      tooltip: 'Gỡ phân công',
                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                      onPressed: () => _removeEventStaff(row),
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}

class AttendeeHomeScreen extends StatefulWidget {
  final bool isLoading;

  const AttendeeHomeScreen({super.key, this.isLoading = false});

  @override
  State<AttendeeHomeScreen> createState() => _AttendeeHomeScreenState();
}

class _AttendeeHomeScreenState extends State<AttendeeHomeScreen> {
  bool _loading = false;
  List<dynamic> _events = [];
  Map<String, int> _attendeeCounts = {};
  Map<String, Map<String, dynamic>> _myTicketsByEvent = {};
  Set<String> _checkedInEventIds = {};

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  DateTime? _parseDateTime(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value.toLocal();
    return DateTime.tryParse(value.toString())?.toLocal();
  }

  String _resolveRawStatus(Map<String, dynamic> event) {
    final stored = (event['status'] ?? 'coming_soon').toString();
    if (stored == 'cancelled') return 'cancelled';

    final start = _parseDateTime(event['start_time']);
    final end = _parseDateTime(event['end_time']);
    if (start == null || end == null) return stored;

    final now = DateTime.now();
    if (now.isBefore(start)) return 'coming_soon';
    if (!now.isAfter(end)) return 'on_going';
    return 'completed';
  }

  String _formatStatusLabel(String? rawStatus) {
    switch (rawStatus) {
      case 'coming_soon':
        return 'Sắp diễn ra';
      case 'on_going':
      case 'ongoing':
        return 'Đang diễn ra';
      case 'completed':
      case 'finished':
        return 'Đã kết thúc';
      case 'cancelled':
        return 'Đã hủy';
      default:
        return 'Sắp diễn ra';
    }
  }

  Future<void> _loadData() async {
    setState(() => _loading = true);
    try {
      final user = context.read<AuthProvider>().currentUser;
      final eventsData = await Supabase.instance.client
          .from('events')
          .select('id, title, start_time, end_time, status, max_participants')
          .order('start_time', ascending: true);

      final eventsList = List<dynamic>.from(eventsData);
      final counts = <String, int>{};
      final myTickets = <String, Map<String, dynamic>>{};
      final checkedEventKeys = <String>{};

      if (eventsList.isNotEmpty) {
        final eventIds = eventsList
            .map((e) => e['id'])
            .where((id) => id != null)
            .toList();

        if (eventIds.isNotEmpty) {
          final attendeesRows = await Supabase.instance.client
              .from('attendees')
              .select('id, event_id, email, ticket_code, ticket_type')
              .inFilter('event_id', eventIds);

          final userEmail = (user?.email ?? '').trim().toLowerCase();
          final myAttendeeIds = <dynamic>[];

          for (final row in List<dynamic>.from(attendeesRows)) {
            final key = '${row['event_id']}';
            counts[key] = (counts[key] ?? 0) + 1;

            final rowEmail = (row['email'] ?? '').toString().trim().toLowerCase();
            if (userEmail.isNotEmpty && rowEmail == userEmail) {
              myTickets[key] = row;
              if (row['id'] != null) myAttendeeIds.add(row['id']);
            }
          }

          if (myAttendeeIds.isNotEmpty) {
            final checkins = await Supabase.instance.client
                .from('checkin_records')
                .select('event_id, attendees_id')
                .inFilter('attendees_id', myAttendeeIds);

            for (final c in List<dynamic>.from(checkins)) {
              if (c['event_id'] != null) {
                checkedEventKeys.add('${c['event_id']}');
              }
            }
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _events = eventsList;
        _attendeeCounts = counts;
        _myTicketsByEvent = myTickets;
        _checkedInEventIds = checkedEventKeys;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Lỗi tải danh sách sự kiện: $e')),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _generateTicketCode(dynamic eventId) {
    final millis = DateTime.now().millisecondsSinceEpoch;
    return 'TKT-$eventId-$millis';
  }

  Future<void> _joinEvent(Map<String, dynamic> event) async {
    final user = context.read<AuthProvider>().currentUser;
    final email = (user?.email ?? '').trim();
    if (email.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Không tìm thấy email tài khoản để đăng ký')),
      );
      return;
    }

    final eventId = event['id'];
    final key = '$eventId';
    final currentCount = _attendeeCounts[key] ?? 0;
    final maxParticipants = event['max_participants'] is int
        ? event['max_participants'] as int
        : int.tryParse('${event['max_participants'] ?? ''}');

    if (maxParticipants != null && currentCount >= maxParticipants) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sự kiện đã đủ số lượng người tham gia')),
      );
      return;
    }

    if (_myTicketsByEvent.containsKey(key)) {
      _openScanQrDialog(targetEvent: event);
      return;
    }

    final fullName = (user?.username?.trim().isNotEmpty == true)
        ? user!.username!.trim()
        : email.split('@').first;
    final ticketCode = _generateTicketCode(eventId);

    await Supabase.instance.client.from('attendees').insert({
      'event_id': eventId,
      'fullname': fullName,
      'email': email,
      'ticket_type': 'standard',
      'ticket_code': ticketCode,
    });

    await _loadData();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Đăng ký tham gia thành công')),
    );
  }

  Future<String?> _submitCheckInWithScannedCode(
  String rawCode, {
  Map<String, dynamic>? targetEvent,
  }) async {
    final cleaned = rawCode.trim();
    if (cleaned.isEmpty) {
      return 'Mã không hợp lệ, hãy nhập lại';
    }

    final match =
      RegExp(r'^EVENT:(\d+)$', caseSensitive: false).firstMatch(cleaned);
    final scannedEventId =
      match != null ? int.tryParse(match.group(1)!) : null;

    if (scannedEventId == null) {
      return 'Mã không hợp lệ, hãy nhập lại';
    }

    if (targetEvent != null && '${targetEvent['id']}' != '$scannedEventId') {
      return 'Mã không hợp lệ, hãy nhập lại';
    }

    final ticket = _myTicketsByEvent['$scannedEventId'];
    if (ticket == null || ticket['id'] == null) {
      return 'Bạn chưa có vé cho sự kiện này';
    }

    if (_checkedInEventIds.contains('$scannedEventId')) {
      return 'Bạn đã check-in sự kiện này rồi';
    }

  await Supabase.instance.client.from('checkin_records').insert({
    'event_id': scannedEventId,
    'attendees_id': ticket['id'],
    'checked_in_at': DateTime.now().toUtc().toIso8601String(),
  });

  await _loadData();
  return null;
  }

  void _openScanQrDialog({Map<String, dynamic>? targetEvent}) {
    final codeCtrl = TextEditingController();
    String? errorMessage;
    bool isProcessing = false;

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> handleCode(String rawCode) async {
            if (isProcessing) return;

            setDialogState(() {
              isProcessing = true;
              errorMessage = null;
            });

            try {
              final err = await _submitCheckInWithScannedCode(
                rawCode,
                targetEvent: targetEvent,
              );

              if (!context.mounted || !dialogContext.mounted) return;

              if (err != null) {
                setDialogState(() {
                  isProcessing = false;
                  errorMessage = err;
                });
                return;
              }

              Navigator.of(dialogContext).pop();
              if (!mounted) return;
              ScaffoldMessenger.of(this.context).showSnackBar(
                const SnackBar(content: Text('Check-in thành công!')),
              );
            } catch (e) {
              if (!context.mounted) return;
              setDialogState(() {
                isProcessing = false;
                errorMessage = 'Lỗi: $e';
              });
            }
          }

          return AlertDialog(
            title: Text(
              targetEvent != null
                  ? 'Check-in: ${targetEvent['title']}'
                  : 'Check-in sự kiện',
            ),
            content: SizedBox(
              width: 360,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (errorMessage != null) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: Colors.red.shade300),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.error_outline,
                              color: Colors.red.shade700,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                errorMessage!,
                                style: TextStyle(
                                  color: Colors.red.shade800,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: SizedBox(
                        height: 200,
                        child: MobileScanner(
                          onDetect: (capture) {
                            if (isProcessing) return;
                            for (final barcode in capture.barcodes) {
                              final raw = barcode.rawValue;
                              if (raw != null && raw.trim().isNotEmpty) {
                                handleCode(raw);
                                break;
                              }
                            }
                          },
                          errorBuilder: (context, error, child) {
                            return Container(
                              color: Colors.black12,
                              alignment: Alignment.center,
                              padding: const EdgeInsets.all(12),
                              child: const Text(
                                'Camera chưa khả dụng. Bạn có thể nhập mã QR từ Staff bên dưới.',
                                textAlign: TextAlign.center,
                                style: TextStyle(fontSize: 13),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: codeCtrl,
                      enabled: !isProcessing,
                      onChanged: (_) {
                        if (errorMessage != null) {
                          setDialogState(() => errorMessage = null);
                        }
                      },
                      onSubmitted: (val) => handleCode(val),
                      decoration: const InputDecoration(
                        labelText: 'Mã QR từ Staff',
                        hintText: 'Ví dụ: EVENT:1',
                        border: OutlineInputBorder(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: isProcessing
                    ? null
                    : () => Navigator.of(dialogContext).pop(),
                child: const Text('Đóng'),
              ),
              ElevatedButton(
                onPressed:
                    isProcessing ? null : () => handleCode(codeCtrl.text),
                child: Text(isProcessing ? 'Đang kiểm tra...' : 'Xác nhận'),
              ),
            ],
          );
        },
      ),
    ).whenComplete(() => codeCtrl.dispose());
  }

  void _showEventDetail(Map<String, dynamic> event) {
    final key = '${event['id']}';
    final title = (event['title'] ?? 'Không có tên').toString();
    final statusLabel = _formatStatusLabel(_resolveRawStatus(event));
    final currentCount = _attendeeCounts[key] ?? 0;
    final maxParticipants = event['max_participants'] ?? 'Không giới hạn';
    final hasTicket = _myTicketsByEvent.containsKey(key);
    final isCheckedIn = _checkedInEventIds.contains(key);
    bool isSubmitting = false;

    showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(title),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Trạng thái: $statusLabel'),
              const SizedBox(height: 8),
              Text('Số người tham gia: $currentCount / $maxParticipants'),
              const SizedBox(height: 8),
              Text(
                'Trạng thái vé: ${hasTicket ? (isCheckedIn ? 'Đã check-in' : 'Đã có vé (Chưa check-in)') : 'Chưa tham gia'}',
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: isSubmitting ? null : () => Navigator.of(dialogContext).pop(),
              child: const Text('Đóng'),
            ),
            ElevatedButton(
              onPressed: isSubmitting
                  ? null
                  : () async {
                      setDialogState(() => isSubmitting = true);
                      try {
                        Navigator.of(dialogContext).pop();
                        if (!hasTicket) {
                          await _joinEvent(event);
                        } else if (!isCheckedIn) {
                          _openScanQrDialog(targetEvent: event);
                        }
                      } catch (e) {
                        if (!context.mounted) return;
                        setDialogState(() => isSubmitting = false);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Thao tác thất bại: $e')),
                        );
                      }
                    },
              child: Text(
                isSubmitting
                    ? 'Đang xử lý...'
                    : (!hasTicket
                        ? 'Tham gia'
                        : (isCheckedIn ? 'Đã check-in' : 'Quét QR check-in')),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading || _loading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    final user = context.watch<AuthProvider>().currentUser;
    final displayName = (user?.username?.trim().isNotEmpty == true)
        ? user!.username!.trim()
        : (user?.email ?? 'Người tham dự');

    return Scaffold(
      appBar: AppBar(
        title: Text('Sự kiện - $displayName'),
        actions: [
          IconButton(
            tooltip: 'Quét mã QR',
            icon: const Icon(Icons.qr_code_scanner),
            onPressed: () => _openScanQrDialog(),
          ),
          IconButton(
            tooltip: 'Tải lại',
            icon: const Icon(Icons.refresh),
            onPressed: _loadData,
          ),
          IconButton(
            tooltip: 'Đăng xuất',
            icon: const Icon(Icons.logout),
            onPressed: () => context.read<AuthProvider>().logout(),
          ),
        ],
      ),
      body: _events.isEmpty
          ? const Center(
              child: Text(
                'Hiện chưa có sự kiện nào',
                style: TextStyle(color: Colors.grey, fontSize: 16),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16.0),
              itemCount: _events.length,
              itemBuilder: (context, index) {
                final event = _events[index];
                final key = '${event['id']}';
                final title = (event['title'] ?? '').toString();
                final statusText = _formatStatusLabel(_resolveRawStatus(event));
                final currentCount = _attendeeCounts[key] ?? 0;
                final maxParticipants = event['max_participants'] ?? '∞';
                final hasTicket = _myTicketsByEvent.containsKey(key);
                final isCheckedIn = _checkedInEventIds.contains(key);

                final badge = isCheckedIn
                    ? ' • Đã check-in'
                    : (hasTicket ? ' • Đã có vé' : '');

                return Card(
                  child: ListTile(
                    title: Text('$title ($statusText)'),
                    subtitle: Text('Người tham gia: $currentCount / $maxParticipants$badge'),
                    trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                    onTap: () => _showEventDetail(event),
                  ),
                );
              },
            ),
    );
  }
}

class StaffScannerScreen extends StatefulWidget {
  final Future<void> Function(String code)? onCodeScanned;

  const StaffScannerScreen({super.key, this.onCodeScanned});

  @override
  State<StaffScannerScreen> createState() => _StaffScannerScreenState();
}

class _StaffScannerScreenState extends State<StaffScannerScreen> {
  bool _loading = false;
  List<dynamic> _events = [];
  Map<String, dynamic>? _selectedEvent;
  int _registeredCount = 0;
  int _checkedInCount = 0;

  @override
  void initState() {
    super.initState();
    _loadEvents();
  }

  DateTime? _parseDateTime(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value.toLocal();
    return DateTime.tryParse(value.toString())?.toLocal();
  }

  String _resolveRawStatus(Map<String, dynamic> event) {
    final stored = (event['status'] ?? 'coming_soon').toString();
    if (stored == 'cancelled') return 'cancelled';

    final start = _parseDateTime(event['start_time']);
    final end = _parseDateTime(event['end_time']);
    if (start == null || end == null) return stored;

    final now = DateTime.now();
    if (now.isBefore(start)) return 'coming_soon';
    if (!now.isAfter(end)) return 'on_going';
    return 'completed';
  }

  String _formatStatusLabel(String? rawStatus) {
    switch (rawStatus) {
      case 'coming_soon':
        return 'Sắp diễn ra';
      case 'on_going':
      case 'ongoing':
        return 'Đang diễn ra';
      case 'completed':
      case 'finished':
        return 'Đã kết thúc';
      case 'cancelled':
        return 'Đã hủy';
      default:
        return 'Sắp diễn ra';
    }
  }

  Future<void> _loadEvents() async {
    setState(() => _loading = true);
    try {
      final data = await Supabase.instance.client
          .from('events')
          .select('id, title, start_time, end_time, status, max_participants')
          .order('start_time', ascending: true);

      final list = List<dynamic>.from(data);

      Map<String, dynamic>? nextSelected;
      if (list.isNotEmpty) {
        if (_selectedEvent != null) {
          nextSelected = list.firstWhere(
            (e) => '${e['id']}' == '${_selectedEvent!['id']}',
            orElse: () => list.first,
          );
        } else {
          nextSelected = list.firstWhere(
            (e) => _resolveRawStatus(e) == 'on_going',
            orElse: () => list.first,
          );
        }
      }

      if (!mounted) return;
      setState(() {
        _events = list;
        _selectedEvent = nextSelected;
      });

      if (nextSelected != null) {
        await _loadEventStats(nextSelected['id']);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Lỗi tải sự kiện: $e')),
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadEventStats(dynamic eventId) async {
    if (eventId == null) return;
    try {
      final attendeesRows = await Supabase.instance.client
          .from('attendees')
          .select('id')
          .eq('event_id', eventId);

      final checkinRows = await Supabase.instance.client
          .from('checkin_records')
          .select('id')
          .eq('event_id', eventId);

      if (!mounted) return;
      setState(() {
        _registeredCount = List.from(attendeesRows).length;
        _checkedInCount = List.from(checkinRows).length;
      });
    } catch (_) {
      // Giữ nguyên số liệu cũ nếu lỗi mạng tạm thời
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selectedEvent;
    final qrPayload = selected != null ? 'EVENT:${selected['id']}' : '';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Staff - Check-in QR'),
        actions: [
          IconButton(
            tooltip: 'Làm mới',
            icon: const Icon(Icons.refresh),
            onPressed: _loadEvents,
          ),
          IconButton(
            tooltip: 'Đăng xuất',
            icon: const Icon(Icons.logout),
            onPressed: () => context.read<AuthProvider>().logout(),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _events.isEmpty
              ? const Center(
                  child: Text(
                    'Chưa có sự kiện nào trên hệ thống',
                    style: TextStyle(color: Colors.grey, fontSize: 16),
                  ),
                )
              : Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20.0),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 440),
                      child: Card(
                        elevation: 4,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(24.0),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              DropdownButtonFormField<String>(
                                value: '${selected!['id']}',
                                decoration: const InputDecoration(
                                  labelText: 'Chọn sự kiện điểm danh',
                                  border: OutlineInputBorder(),
                                ),
                                items: _events.map((e) {
                                  final title = (e['title'] ?? '').toString();
                                  final status = _formatStatusLabel(_resolveRawStatus(e));
                                  return DropdownMenuItem<String>(
                                    value: '${e['id']}',
                                    child: Text('$title ($status)'),
                                  );
                                }).toList(),
                                onChanged: (val) async {
                                  if (val == null) return;
                                  final found = _events.firstWhere(
                                    (e) => '${e['id']}' == val,
                                  );
                                  setState(() => _selectedEvent = found);
                                  await _loadEventStats(found['id']);
                                },
                              ),
                              const SizedBox(height: 20),
                              Center(
                                child: QrImageView(
                                  data: qrPayload,
                                  version: QrVersions.auto,
                                  size: 220,
                                ),
                              ),
                              const SizedBox(height: 12),
                              SelectableText(
                                qrPayload,
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF00A859),
                                ),
                              ),
                              const SizedBox(height: 6),
                              const Text(
                                'Người tham dự quét mã QR này để check-in',
                                textAlign: TextAlign.center,
                                style: TextStyle(color: Colors.grey, fontSize: 13),
                              ),
                              const Divider(height: 28),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceAround,
                                children: [
                                  Column(
                                    children: [
                                      Text(
                                        '$_checkedInCount',
                                        style: const TextStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.bold,
                                          color: Color(0xFF00A859),
                                        ),
                                      ),
                                      const Text('Đã check-in', style: TextStyle(fontSize: 12)),
                                    ],
                                  ),
                                  Column(
                                    children: [
                                      Text(
                                        '$_registeredCount',
                                        style: const TextStyle(
                                          fontSize: 22,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      const Text('Đã đăng ký', style: TextStyle(fontSize: 12)),
                                    ],
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
    );
  }
}

class OrganizerDashboard extends StatefulWidget {
  final List<String> eventList;
  final VoidCallback? onCreateEventPressed;
  final bool isLoading;

  const OrganizerDashboard({
    super.key,
    this.eventList = const [],
    this.onCreateEventPressed,
    this.isLoading = false,
  });

  @override
  State<OrganizerDashboard> createState() => _OrganizerDashboardState();
}

class _OrganizerDashboardState extends State<OrganizerDashboard> {
  bool _loadingEvents = false;
  List<dynamic> _events = [];
  Map<String, int> _attendeeCounts = {};

  @override
  void initState() {
    super.initState();
    _fetchEvents();
  }

  DateTime? _parseDateTime(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value.toLocal();
    return DateTime.tryParse(value.toString())?.toLocal();
  }

  String _resolveRawStatus(Map<String, dynamic> event) {
    final stored = (event['status'] ?? 'coming_soon').toString();
    if (stored == 'cancelled') return 'cancelled';

    final start = _parseDateTime(event['start_time']);
    final end = _parseDateTime(event['end_time']);
    if (start == null || end == null) return stored;

    final now = DateTime.now();
    if (now.isBefore(start)) return 'coming_soon';
    if (!now.isAfter(end)) return 'on_going';
    return 'completed';
  }

  String _formatStatusLabel(String? rawStatus) {
    switch (rawStatus) {
      case 'coming_soon':
        return 'Sắp diễn ra';
      case 'on_going':
      case 'ongoing':
        return 'Đang diễn ra';
      case 'completed':
      case 'finished':
        return 'Đã kết thúc';
      case 'cancelled':
        return 'Đã hủy';
      default:
        return 'Sắp diễn ra';
    }
  }

  Future<void> _fetchEvents() async {
    setState(() => _loadingEvents = true);
    try {
      final user = context.read<AuthProvider>().currentUser;
      var query = Supabase.instance.client
          .from('events')
          .select('id, title, start_time, end_time, status, organizer_id, organizer_role, max_participants');

      if (user != null && user.id.isNotEmpty) {
        query = query.eq('organizer_id', user.id);
      }

      final data = await query.order('start_time', ascending: true);
      final eventsList = List<dynamic>.from(data);

      final counts = <String, int>{};
      if (eventsList.isNotEmpty) {
        final eventIds = eventsList
            .map((e) => e['id'])
            .where((id) => id != null)
            .toList();

        if (eventIds.isNotEmpty) {
          final attendeesRows = await Supabase.instance.client
              .from('attendees')
              .select('event_id')
              .inFilter('event_id', eventIds);

          for (final row in List<dynamic>.from(attendeesRows)) {
            final key = '${row['event_id']}';
            counts[key] = (counts[key] ?? 0) + 1;
          }
        }
      }

      if (!mounted) return;
      setState(() {
        _events = eventsList;
        _attendeeCounts = counts;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Lỗi tải sự kiện: $e')),
      );
    } finally {
      if (mounted) setState(() => _loadingEvents = false);
    }
  }

  Future<void> _showEventDetailDialog(Map<String, dynamic> event) async {
    final title = (event['title'] ?? 'Không có tên').toString();
    final eventId = event['id'];
    final eventIdKey = '$eventId';
    final currentCount = _attendeeCounts[eventIdKey] ?? 0;
    final maxParticipants = event['max_participants'] ?? 'Không giới hạn';
    String selectedStatus = _resolveRawStatus(event);
    bool isUpdating = false;

    final updated = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> saveStatus() async {
              if (eventId == null) return;
              setDialogState(() => isUpdating = true);
              try {
                await Supabase.instance.client
                    .from('events')
                    .update({'status': selectedStatus})
                    .eq('id', eventId);

                if (!dialogContext.mounted) return;
                Navigator.of(dialogContext).pop(true);
              } catch (e) {
                if (!context.mounted) return;
                setDialogState(() => isUpdating = false);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Cập nhật trạng thái thất bại: $e')),
                );
              }
            }

            return AlertDialog(
              title: Text(title),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Trạng thái hiện tại: ${_formatStatusLabel(selectedStatus)}'),
                  const SizedBox(height: 8),
                  Text('Số người tham gia: $currentCount / $maxParticipants'),
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    value: selectedStatus,
                    decoration: const InputDecoration(
                      labelText: 'Đổi trạng thái sự kiện',
                      border: OutlineInputBorder(),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'coming_soon', child: Text('Sắp diễn ra')),
                      DropdownMenuItem(value: 'on_going', child: Text('Đang diễn ra')),
                      DropdownMenuItem(value: 'completed', child: Text('Đã kết thúc')),
                      DropdownMenuItem(value: 'cancelled', child: Text('Đã hủy')),
                    ],
                    onChanged: isUpdating
                        ? null
                        : (val) {
                            if (val != null) {
                              setDialogState(() => selectedStatus = val);
                            }
                          },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: isUpdating ? null : () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Đóng'),
                ),
                ElevatedButton(
                  onPressed: isUpdating ? null : saveStatus,
                  child: Text(isUpdating ? 'Đang lưu...' : 'Lưu trạng thái'),
                ),
              ],
            );
          },
        );
      },
    );

    if (updated == true) {
      await _fetchEvents();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Đã cập nhật trạng thái sự kiện')),
      );
    }
  }

  Future<void> _showCreateEventDialog() async {
    final user = context.read<AuthProvider>().currentUser;
    final titleCtrl = TextEditingController();
    final maxParticipantsCtrl = TextEditingController(text: '100');
    DateTime startTime = DateTime.now().add(const Duration(hours: 1));
    DateTime endTime = DateTime.now().add(const Duration(hours: 3));
    bool isSaving = false;

    final created = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> pickStart() async {
              final date = await showDatePicker(
                context: context,
                initialDate: startTime,
                firstDate: DateTime(2020),
                lastDate: DateTime(2100),
              );
              if (date == null || !context.mounted) return;
              final time = await showTimePicker(
                context: context,
                initialTime: TimeOfDay.fromDateTime(startTime),
              );
              if (time == null) return;
              setDialogState(() {
                startTime = DateTime(date.year, date.month, date.day, time.hour, time.minute);
                if (!endTime.isAfter(startTime)) {
                  endTime = startTime.add(const Duration(hours: 2));
                }
              });
            }

            Future<void> pickEnd() async {
              final date = await showDatePicker(
                context: context,
                initialDate: endTime,
                firstDate: DateTime(2020),
                lastDate: DateTime(2100),
              );
              if (date == null || !context.mounted) return;
              final time = await showTimePicker(
                context: context,
                initialTime: TimeOfDay.fromDateTime(endTime),
              );
              if (time == null) return;
              setDialogState(() {
                endTime = DateTime(date.year, date.month, date.day, time.hour, time.minute);
              });
            }

            Future<void> submit() async {
              final title = titleCtrl.text.trim();
              if (title.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Vui lòng nhập tên sự kiện')),
                );
                return;
              }
              if (!endTime.isAfter(startTime)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Thời gian kết thúc phải sau thời gian bắt đầu')),
                );
                return;
              }

              final maxParticipants = int.tryParse(maxParticipantsCtrl.text.trim());
              if (maxParticipants == null || maxParticipants <= 0) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Số người tham gia tối đa phải là số nguyên lớn hơn 0')),
                );
                return;
              }

              final organizerId = user?.id.trim() ?? '';
              if (organizerId.isEmpty) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Không tìm thấy thông tin người tổ chức')),
                );
                return;
              }

              final organizerRole = user?.role == UserRole.admin ? 'admin' : 'organizer';

              setDialogState(() => isSaving = true);
              try {
                await Supabase.instance.client.from('events').insert({
                  'title': title,
                  'start_time': startTime.toUtc().toIso8601String(),
                  'end_time': endTime.toUtc().toIso8601String(),
                  'status': 'coming_soon',
                  'max_participants': maxParticipants,
                  'organizer_id': organizerId,
                  'organizer_role': organizerRole,
                });

                if (!dialogContext.mounted) return;
                Navigator.of(dialogContext).pop(true);
              } catch (e) {
                if (!context.mounted) return;
                setDialogState(() => isSaving = false);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Tạo sự kiện thất bại: $e')),
                );
              }
            }

            return AlertDialog(
              title: const Text('Tạo sự kiện mới'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                      controller: titleCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Tên sự kiện',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: maxParticipantsCtrl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Số người tham gia tối đa',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Bắt đầu'),
                      subtitle: Text(startTime.toLocal().toString().substring(0, 16)),
                      trailing: const Icon(Icons.calendar_today),
                      onTap: pickStart,
                    ),
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Kết thúc'),
                      subtitle: Text(endTime.toLocal().toString().substring(0, 16)),
                      trailing: const Icon(Icons.calendar_today),
                      onTap: pickEnd,
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.of(dialogContext).pop(false),
                  child: const Text('Hủy'),
                ),
                ElevatedButton(
                  onPressed: isSaving ? null : submit,
                  child: Text(isSaving ? 'Đang lưu...' : 'Lưu'),
                ),
              ],
            );
          },
        );
      },
    );

    titleCtrl.dispose();
    maxParticipantsCtrl.dispose();

    if (created == true) {
      await _fetchEvents();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Đã tạo sự kiện thành công')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isLoading || _loadingEvents) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Organizer - Event Management'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _fetchEvents,
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: () => context.read<AuthProvider>().logout(),
          ),
          IconButton(
          tooltip: 'Đổi tên hiển thị',
          icon: const Icon(Icons.edit),
          onPressed: () => showEditProfileNameDialog(context),
          ),
        ],
      ),
      body: _events.isEmpty
          ? const Center(
              child: Text(
                'Chưa có sự kiện nào',
                style: TextStyle(color: Colors.grey, fontSize: 16),
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16.0),
              itemCount: _events.length,
              itemBuilder: (context, index) {
                final event = _events[index];
                final title = (event['title'] ?? '').toString();
                final statusText = _formatStatusLabel(_resolveRawStatus(event));

                return Card(
                  child: ListTile(
                    title: Text('$title ($statusText)'),
                    trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                    onTap: () => _showEventDetailDialog(event),
                  ),
                );
              },
            ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: widget.onCreateEventPressed ?? _showCreateEventDialog,
        icon: const Icon(Icons.add),
        label: const Text('Create Event'),
      ),
    );
  }
}
  
class AuthScreen extends StatefulWidget {
  const AuthScreen({super.key});

  @override
  State<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends State<AuthScreen> {
  bool _isLoginMode = true;

  final UserRole _defaultRole = UserRole.attendee;

  final _usernameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();

  static const Color vneid = Color(0xFF00A859);

  @override
  void dispose() {
    _usernameCtrl.dispose();
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _handleSubmit() async {
    final username = _usernameCtrl.text.trim();
    final password = _passwordCtrl.text;
    final email = _emailCtrl.text.trim();

    if (username.isEmpty || password.isEmpty || (!_isLoginMode && email.isEmpty)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Vui lòng điền đầy đủ thông tin')),
      );
      return;
    }

    final auth = context.read<AuthProvider>();

    try {
      if (_isLoginMode) {
        await auth.login(
          username,
          password,
        );
      } else {
        await auth.register(
          username,
          email,
          password,
          role: _defaultRole, 
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Thao tác thất bại: ${e.toString()}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLoading = context.watch<AuthProvider>().isLoading;

    return Scaffold(
      backgroundColor: const Color(0xFFF5F6F8),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(
              horizontal: 24.0,
              vertical: 20.0,
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: vneid.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.shield,
                      size: 60,
                      color: vneid,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                const Text(
                  'WORKSHOP SYSTEM',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF1E293B),
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 32),
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.04),
                        blurRadius: 16,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        _isLoginMode ? 'Thông tin đăng nhập' : 'Thông tin đăng ký',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF1E293B),
                        ),
                      ),
                      const SizedBox(height: 20),

               
                      TextField(
                        controller: _usernameCtrl,
                        decoration: InputDecoration(
                          labelText: 'Tên tài khoản',
                          prefixIcon: const Icon(
                            Icons.person_outline,
                            color: vneid,
                          ),
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      if (!_isLoginMode) ...[
                        TextField(
                          controller: _emailCtrl,
                          keyboardType: TextInputType.emailAddress,
                          decoration: InputDecoration(
                            labelText: 'Email',
                            prefixIcon: const Icon(
                              Icons.email_outlined,
                              color: vneid,
                            ),
                            filled: true,
                            fillColor: const Color(0xFFF8FAFC),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(12),
                              borderSide: BorderSide.none,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                      ],
                      TextField(
                        controller: _passwordCtrl,
                        obscureText: true,
                        decoration: InputDecoration(
                          labelText: 'Mật khẩu',
                          prefixIcon: const Icon(
                            Icons.lock_outline,
                            color: vneid,
                          ),
                          filled: true,
                          fillColor: const Color(0xFFF8FAFC),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      SizedBox(
                        height: 50,
                        child: ElevatedButton(
                          onPressed: isLoading ? null : _handleSubmit,
                          style: ElevatedButton.styleFrom(
                            backgroundColor: vneid,
                            foregroundColor: Colors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(25),
                            ),
                          ),
                          child: isLoading
                              ? const SizedBox(
                                  height: 24,
                                  width: 24,
                                  child: CircularProgressIndicator(
                                    color: Colors.white,
                                    strokeWidth: 2.5,
                                  ),
                                )
                              : Text(
                                  _isLoginMode ? 'ĐĂNG NHẬP' : 'ĐĂNG KÝ',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      _isLoginMode ? 'Bạn chưa có TK? ' : 'Đã có tài khoản? ',
                      style: const TextStyle(color: Color(0xFF64748B)),
                    ),
                    GestureDetector(
                      onTap: () {
                        setState(() {
                          _isLoginMode = !_isLoginMode;
                        });
                      },
                      child: Text(
                        _isLoginMode ? 'Đăng ký' : 'Đăng nhập',
                        style: const TextStyle(
                          color: vneid,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
   await Supabase.initialize(
    url: 'https://bklvwttuwcurioedoiyi.supabase.co',
    anonKey: 'sb_publishable_tzMgb0Z-6YPRj7igY2CclA_hDxqLrFo',
  );
  runApp(
    ChangeNotifierProvider(
      create: (_) => AuthProvider(),
      child: const WorkshopApp(),
    ),
  );
}

class WorkshopApp extends StatelessWidget {
  const WorkshopApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Workshop System',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF00A859)),
      ),
      home: Consumer<AuthProvider>(
        builder: (context, auth, _) {
          if (auth.currentUser == null) {
            return const AuthScreen();
          }

          switch (auth.currentUser!.role) {
            case UserRole.admin:
              return AdminDashboard(
                isLoading: auth.isLoading,
              );
            case UserRole.attendee:
              return AttendeeHomeScreen(
                isLoading: auth.isLoading,
              );
            case UserRole.staff:
              return const StaffScannerScreen();
            case UserRole.organizer:
              return OrganizerDashboard(
                isLoading: auth.isLoading,
              );
          }
        },
      ),
    );
  }
}
