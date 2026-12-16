import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Bí danh cho danh mục (UserMarginProfile).
///
/// Tên thật của danh mục (thường là tên khách) chỉ nằm trên máy này, trong bộ nhớ an toàn
/// (`flutter_secure_storage`). Server Finwealth, Mr.Wealth và MCP chỉ nhận **bí danh**
/// (trường `account_name`). Mở trên web / máy khác chỉ thấy bí danh.
///
/// Tuỳ chọn (mặc định tắt): ai có comm-radar thì đặt địa chỉ + token đọc bảng bí danh;
/// mỗi danh mục nối với một "người" bên comm-radar và dùng bí danh của người đó.
/// Chỉ gọi API của comm-radar (`GET /internal/aliases`, `POST /internal/aliases/match`).
class PortfolioAliasService {
  PortfolioAliasService({KeyValueStore? store, RadarClient? radar})
      : _store = store ?? SecureKeyValueStore(),
        _radar = radar ?? DioRadarClient();

  static final PortfolioAliasService instance = PortfolioAliasService();

  static const maxAlias = 40;
  static const _kProfiles = 'portfolio_alias_profiles_v1';
  static const _kRadarUrl = 'portfolio_alias_radar_url';
  static const _kRadarToken = 'portfolio_alias_radar_token';

  final KeyValueStore _store;
  final RadarClient _radar;
  Map<String, PortfolioAliasEntry>? _cache;

  // ------------------------------------------------------------ dữ liệu trên máy

  Future<Map<String, PortfolioAliasEntry>> _all() async {
    if (_cache != null) return _cache!;
    final raw = await _store.read(_kProfiles);
    final out = <String, PortfolioAliasEntry>{};
    if (raw != null && raw.isNotEmpty) {
      try {
        final m = jsonDecode(raw);
        if (m is Map) {
          m.forEach((k, v) {
            if (v is Map) out['$k'] = PortfolioAliasEntry.fromJson(Map<String, dynamic>.from(v));
          });
        }
      } catch (_) {/* hỏng thì coi như trống */}
    }
    return _cache = out;
  }

  Future<void> _save() async {
    final all = await _all();
    all.removeWhere((_, e) => e.isEmpty);
    await _store.write(_kProfiles, jsonEncode(all.map((k, e) => MapEntry(k, e.toJson()))));
  }

  Future<PortfolioAliasEntry?> entry(int id) async => (await _all())['$id'];

  /// Tên hiện trên máy này: tên thật nếu có, không thì tên trên server (là bí danh hoặc tên cũ).
  Future<String> displayName(int id, String serverName) async {
    final real = (await entry(id))?.realName ?? '';
    return real.isNotEmpty ? real : serverName;
  }

  Future<Map<int, String>> realNames() async {
    final out = <int, String>{};
    (await _all()).forEach((k, e) {
      final id = int.tryParse(k);
      if (id != null && e.realName.isNotEmpty) out[id] = e.realName;
    });
    return out;
  }

  /// Ghi nhớ tên thật của danh mục [id] (chỉ trên máy). Tên thật trùng bí danh thì khỏi lưu.
  Future<void> setRealName(int id, String realName, {required String alias}) async {
    final all = await _all();
    final e = all['$id'] ?? PortfolioAliasEntry();
    final real = _clean(realName);
    e.realName = (real == _clean(alias)) ? '' : real;
    all['$id'] = e;
    await _save();
  }

  Future<void> forget(int id) async {
    (await _all()).remove('$id');
    await _save();
  }

  static String _clean(String s) => s.trim().replaceAll(RegExp(r'\s+'), ' ');

  /// Kiểm tra bí danh trước khi gửi lên server. Trả thông báo lỗi, hoặc null nếu hợp lệ.
  static String? validateAlias(String alias, {String realName = ''}) {
    final a = _clean(alias);
    if (a.isEmpty) return 'Nhập bí danh';
    if (a.length > maxAlias) return 'Bí danh tối đa $maxAlias ký tự';
    if (realName.isNotEmpty && fold(a) == fold(realName)) {
      return 'Bí danh đang trùng tên thật';
    }
    return null;
  }

  /// Bí danh mặc định khi chưa có: "Danh mục N" (N chưa dùng trong [taken]).
  static String defaultAlias(Iterable<String> taken) {
    final used = taken.map(fold).toSet();
    for (var n = 1;; n++) {
      final a = 'Danh mục $n';
      if (!used.contains(fold(a))) return a;
    }
  }

  /// Thêm " (2)", " (3)"… nếu [alias] đã có ở danh mục khác (Mr.Wealth vẫn phân biệt được).
  static String uniqueAlias(String alias, Iterable<String> others) {
    final used = others.map(fold).toSet();
    final base = _clean(alias);
    if (!used.contains(fold(base))) return base;
    for (var n = 2;; n++) {
      final head = base.length > maxAlias - 5 ? base.substring(0, maxAlias - 5) : base;
      final a = '$head ($n)';
      if (!used.contains(fold(a))) return a;
    }
  }

  /// So tên không phân biệt hoa thường, dấu, khoảng trắng thừa.
  static String fold(String s) {
    const from = 'àáạảãâầấậẩẫăằắặẳẵèéẹẻẽêềếệểễìíịỉĩòóọỏõôồốộổỗơờớợởỡùúụủũưừứựửữỳýỵỷỹđ';
    const to = 'aaaaaaaaaaaaaaaaaeeeeeeeeeeeiiiiiooooooooooooooooouuuuuuuuuuuyyyyyd';
    final lower = s.toLowerCase();
    final b = StringBuffer();
    for (final ch in lower.split('')) {
      final i = from.indexOf(ch);
      b.write(i >= 0 ? to[i] : ch);
    }
    return b.toString().trim().replaceAll(RegExp(r'\s+'), ' ');
  }

  // ------------------------------------------------------------ comm-radar (tuỳ chọn)

  Future<RadarConnection> connection() async {
    final url = await _store.read(_kRadarUrl) ?? '';
    final token = await _store.read(_kRadarToken) ?? '';
    return RadarConnection(url: url, token: token);
  }

  /// Lưu địa chỉ + token. Token trống = giữ token cũ. Địa chỉ trống = tắt.
  Future<void> saveConnection(String url, String token) async {
    url = url.trim();
    token = token.trim();
    if (url.isEmpty) {
      await _store.delete(_kRadarUrl);
      await _store.delete(_kRadarToken);
      return;
    }
    if (!RegExp(r'^https?://\S+$').hasMatch(url) || url.length > 300) {
      throw const AliasException('Địa chỉ phải bắt đầu bằng http:// hoặc https://');
    }
    if (token.isEmpty) token = (await connection()).token;
    if (token.length < 24) {
      throw const AliasException('Cần token đọc bảng bí danh (ít nhất 24 ký tự)');
    }
    await _store.write(_kRadarUrl, url);
    await _store.write(_kRadarToken, token);
  }

  /// Bảng người bên comm-radar. Chưa kết nối → bảng rỗng.
  Future<RadarTable> table() async {
    final c = await connection();
    if (!c.enabled) return RadarTable.empty;
    return RadarTable.parse(await _radar.getTable(c.url, c.token));
  }

  /// Gợi ý người cho các tên thật (comm-radar so bằng code trước, LLM local sau).
  /// Lỗi thì trả rỗng (giao diện lùi về so tên tại chỗ).
  Future<Map<String, RadarMatch>> match(List<String> names) async {
    final c = await connection();
    final list = names.where((n) => n.isNotEmpty && n.length <= 100).toSet().toList();
    if (!c.enabled || list.isEmpty) return {};
    final out = <String, RadarMatch>{};
    final url = '${c.url.replaceAll(RegExp(r'/+$'), '')}/match';
    for (var i = 0; i < list.length; i += 100) {
      try {
        final body = await _radar.postMatch(url, c.token, list.sublist(i, (i + 100).clamp(0, list.length)));
        for (final m in (body['matches'] as List?) ?? const []) {
          if (m is Map && m['name'] != null) {
            out.putIfAbsent(fold('${m['name']}'), () => RadarMatch.fromJson(Map<String, dynamic>.from(m)));
          }
        }
      } catch (_) {
        return out;
      }
    }
    return out;
  }

  Future<void> link(int id, String key) async {
    final all = await _all();
    final e = all['$id'] ?? PortfolioAliasEntry();
    e.personKey = key;
    e.rejected.remove(key);
    all['$id'] = e;
    await _save();
  }

  Future<void> unlink(int id) async {
    final e = (await _all())['$id'];
    if (e == null) return;
    e.personKey = '';
    await _save();
  }

  Future<void> reject(int id, String key) async {
    final all = await _all();
    final e = all['$id'] ?? PortfolioAliasEntry();
    if (!e.rejected.contains(key)) e.rejected.add(key);
    if (e.personKey == key) e.personKey = '';
    all['$id'] = e;
    await _save();
  }

  /// Bí danh nên gửi lên server cho danh mục [id]: bí danh của người đã nối bên comm-radar
  /// (theo `moved` khi hai người bị gộp), hoặc tên trên server như hiện tại.
  String wantedAlias(PortfolioAliasEntry? e, String serverName, RadarTable t) {
    final person = (e == null || e.personKey.isEmpty) ? null : t.person(e.personKey);
    return person?.alias ?? serverName;
  }

  /// Gợi ý (chưa nối, chưa bị từ chối): kết quả comm-radar trước, rồi trùng tên trong bảng.
  RadarPerson? suggestion(PortfolioAliasEntry? e, String realName, RadarTable t, Map<String, RadarMatch> matches) {
    if (realName.isEmpty || (e?.personKey.isNotEmpty ?? false)) return null;
    final rejected = e?.rejected ?? const <String>[];
    final m = matches[fold(realName)];
    RadarPerson? p;
    if (m != null && m.key.isNotEmpty) p = t.person(m.key);
    p ??= t.byName(realName);
    if (p == null || rejected.contains(p.key)) return null;
    return p;
  }

  // ------------------------------------------------------------ server Finwealth

  /// Đổi tên danh mục trên server thành [alias], giữ nguyên số liệu (đọc về rồi ghi lại).
  static Future<void> renameOnServer(Dio dio, String endpoint, int id, String alias) async {
    final resp = await dio.get(endpoint, queryParameters: {'id': id});
    final d = resp.data;
    if (d is! Map) throw const AliasException('Không đọc được danh mục');
    await dio.post(endpoint, data: {
      'id': id,
      'account_name': _clean(alias),
      'cash_balance': d['cash_balance'],
      'credit_limit': d['credit_limit'],
      'mm_ratio': d['mm_ratio'],
      'portfolio_data': d['portfolio_data'] ?? const [],
    });
  }
}

class PortfolioAliasEntry {
  PortfolioAliasEntry({this.realName = '', this.personKey = '', List<String>? rejected})
      : rejected = rejected ?? <String>[];

  String realName;
  String personKey;
  final List<String> rejected;

  bool get isEmpty => realName.isEmpty && personKey.isEmpty && rejected.isEmpty;

  factory PortfolioAliasEntry.fromJson(Map<String, dynamic> j) => PortfolioAliasEntry(
        realName: '${j['real'] ?? ''}',
        personKey: '${j['key'] ?? ''}',
        rejected: ((j['rejected'] as List?) ?? const []).map((e) => '$e').toList(),
      );

  Map<String, dynamic> toJson() => {
        if (realName.isNotEmpty) 'real': realName,
        if (personKey.isNotEmpty) 'key': personKey,
        if (rejected.isNotEmpty) 'rejected': rejected,
      };
}

class AliasException implements Exception {
  const AliasException(this.message);
  final String message;
  @override
  String toString() => message;
}

class RadarConnection {
  const RadarConnection({required this.url, required this.token});
  final String url;
  final String token;
  bool get enabled => url.isNotEmpty && token.isNotEmpty;
  String get tokenTail => token.length >= 4 ? token.substring(token.length - 4) : '';
}

class RadarPerson {
  const RadarPerson({required this.key, required this.alias, required this.names});
  final String key;
  final String alias;
  final List<String> names;
}

class RadarMatch {
  const RadarMatch({required this.key, required this.by});
  final String key;
  final String by; // code | llm | pending | ''
  factory RadarMatch.fromJson(Map<String, dynamic> j) => RadarMatch(key: '${j['key'] ?? ''}', by: '${j['by'] ?? ''}');
}

class RadarTable {
  RadarTable(this.people, this.moved);
  final List<RadarPerson> people;
  final Map<String, String> moved;

  static final empty = RadarTable(const [], const {});

  factory RadarTable.parse(dynamic body) {
    if (body is! Map || body['entries'] is! List) {
      throw const AliasException('comm-radar trả bảng không đúng dạng');
    }
    final people = <RadarPerson>[];
    for (final e in body['entries'] as List) {
      if (e is! Map) continue;
      final alias = '${e['alias'] ?? ''}'.trim();
      final key = '${e['key'] ?? ''}'.trim();
      if (alias.isEmpty || alias.length > PortfolioAliasService.maxAlias || key.isEmpty) continue;
      final names = ((e['names'] as List?) ?? const []).map((n) => '$n'.trim()).where((n) => n.isNotEmpty).toList();
      people.add(RadarPerson(key: key, alias: alias, names: names));
    }
    final moved = <String, String>{};
    final raw = body['moved'];
    if (raw is Map) raw.forEach((k, v) => moved['$k'] = '$v');
    people.sort((a, b) => PortfolioAliasService.fold(a.alias).compareTo(PortfolioAliasService.fold(b.alias)));
    return RadarTable(people, moved);
  }

  RadarPerson? person(String key) {
    final seen = <String>{};
    while (moved.containsKey(key) && seen.add(key)) {
      key = moved[key]!;
    }
    for (final p in people) {
      if (p.key == key) return p;
    }
    return null;
  }

  RadarPerson? byName(String name) {
    final f = PortfolioAliasService.fold(name);
    for (final p in people) {
      if (PortfolioAliasService.fold(p.alias) == f || p.names.any((n) => PortfolioAliasService.fold(n) == f)) {
        return p;
      }
    }
    return null;
  }
}

// ------------------------------------------------------------ cổng ra ngoài (thay được khi test)

abstract class KeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

class SecureKeyValueStore implements KeyValueStore {
  SecureKeyValueStore([FlutterSecureStorage? storage]) : _s = storage ?? const FlutterSecureStorage();
  final FlutterSecureStorage _s;
  @override
  Future<String?> read(String key) => _s.read(key: key);
  @override
  Future<void> write(String key, String value) => _s.write(key: key, value: value);
  @override
  Future<void> delete(String key) => _s.delete(key: key);
}

abstract class RadarClient {
  Future<dynamic> getTable(String url, String token);
  Future<Map<String, dynamic>> postMatch(String url, String token, List<String> names);
}

class DioRadarClient implements RadarClient {
  DioRadarClient([Dio? dio])
      : _dio = dio ??
            Dio(BaseOptions(
              // Qua Tailscale, lượt đầu (đánh thức đường hầm / relay) có thể mất vài giây.
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 15),
            ));
  final Dio _dio;

  Options _opts(String token) => Options(headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'application/json',
      });

  @override
  Future<dynamic> getTable(String url, String token) async {
    try {
      return (await _dio.get(url, options: _opts(token))).data;
    } on DioException catch (e) {
      throw AliasException(_why(e));
    }
  }

  @override
  Future<Map<String, dynamic>> postMatch(String url, String token, List<String> names) async {
    try {
      final r = await _dio.post(url, data: {'names': names}, options: _opts(token));
      return r.data is Map ? Map<String, dynamic>.from(r.data as Map) : <String, dynamic>{};
    } on DioException catch (e) {
      throw AliasException(_why(e));
    }
  }

  static String _why(DioException e) => describeError(e, web: kIsWeb, origin: kIsWeb ? Uri.base.origin : '');

  /// Lời báo lỗi cho người dùng — tách theo nguyên nhân, không chứa địa chỉ hay token.
  static String describeError(DioException e, {bool web = false, String origin = ''}) {
    final code = e.response?.statusCode;
    if (code == 401 || code == 403) return 'comm-radar từ chối token';
    if (code == 404) return 'comm-radar chưa có bảng bí danh';
    if (code != null) return 'comm-radar trả mã $code';
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return 'comm-radar không trả lời kịp — máy này đã bật Tailscale chưa?';
      case DioExceptionType.badCertificate:
        return 'Chứng chỉ HTTPS của comm-radar không hợp lệ';
      default:
        break;
    }
    if (web) {
      // Trình duyệt chặn lời gọi khác nguồn khi comm-radar chưa cho phép trang này (CORS), và không cho
      // trang biết lý do — thiếu CORS và mất mạng trông giống hệt nhau.
      final o = origin.isEmpty ? 'địa chỉ trang này' : origin;
      return 'Trình duyệt chặn hoặc không tới được comm-radar. Thêm ALIASES_CORS_ORIGINS=$o '
          'vào .env của comm-radar rồi khởi động lại; vẫn lỗi thì kiểm Tailscale.';
    }
    return 'Không kết nối được comm-radar — máy này đã bật Tailscale chưa?';
  }

}
