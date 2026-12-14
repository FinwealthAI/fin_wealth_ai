import 'package:dio/dio.dart';
import 'package:flutter/material.dart';

import '../../config/api_config.dart';
import '../../services/portfolio_alias_service.dart';
import '../../theme/theme.dart';
import '../../widgets/common/common.dart';

/// Màn "Bí danh danh mục": tên thật của từng danh mục chỉ lưu trên máy này,
/// server Finwealth và Mr.Wealth chỉ thấy bí danh. Kết nối comm-radar là tuỳ chọn.
class PortfolioAliasScreenV2 extends StatefulWidget {
  const PortfolioAliasScreenV2({super.key, required this.dio, this.service});

  final Dio dio;
  final PortfolioAliasService? service;

  @override
  State<PortfolioAliasScreenV2> createState() => _PortfolioAliasScreenV2State();
}

class _Row {
  _Row({required this.id, required this.serverName, required this.entry});
  final int id;
  String serverName;
  PortfolioAliasEntry? entry;
}

class _PortfolioAliasScreenV2State extends State<PortfolioAliasScreenV2> {
  PortfolioAliasService get _svc => widget.service ?? PortfolioAliasService.instance;

  final _urlCtrl = TextEditingController();
  final _tokenCtrl = TextEditingController();
  RadarConnection _conn = const RadarConnection(url: '', token: '');
  RadarTable _table = RadarTable.empty;
  Map<String, RadarMatch> _matches = const {};
  String? _radarError;
  List<_Row> _rows = const [];
  bool _loading = true;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _tokenCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final resp = await widget.dio.get(ApiConfig.marginProfiles);
      final list = ((resp.data is Map ? resp.data['profiles'] : null) as List?) ?? const [];
      final rows = <_Row>[];
      for (final p in list.whereType<Map>()) {
        final id = (p['id'] as num?)?.toInt();
        if (id == null) continue;
        rows.add(_Row(id: id, serverName: '${p['account_name'] ?? ''}', entry: await _svc.entry(id)));
      }
      _conn = await _svc.connection();
      _urlCtrl.text = _conn.url;
      _tokenCtrl.clear();
      _radarError = null;
      _table = RadarTable.empty;
      _matches = const {};
      if (_conn.enabled) {
        try {
          _table = await _svc.table();
          _matches = await _svc.match([
            for (final r in rows)
              if ((r.entry?.realName ?? '').isNotEmpty && (r.entry?.personKey ?? '').isEmpty) r.entry!.realName
          ]);
        } on AliasException catch (e) {
          _radarError = e.message;
        }
      }
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Không tải được danh mục.';
        _loading = false;
      });
    }
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Iterable<String> _otherNames(int id) => _rows.where((r) => r.id != id).map((r) => r.serverName);

  /// Đổi bí danh trên server (nếu khác) và ghi tên thật trên máy.
  Future<void> _apply(_Row r, {required String realName, required String alias}) async {
    setState(() => _busy = true);
    try {
      final unique = PortfolioAliasService.uniqueAlias(alias, _otherNames(r.id));
      if (unique != r.serverName) {
        await PortfolioAliasService.renameOnServer(widget.dio, ApiConfig.marginProfiles, r.id, unique);
        r.serverName = unique;
      }
      await _svc.setRealName(r.id, realName, alias: unique);
      r.entry = await _svc.entry(r.id);
      if (mounted) _snack('Đã lưu. Finwealth và Mr.Wealth thấy "$unique".');
    } catch (e) {
      if (mounted) _snack('Lỗi lưu: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _edit(_Row r) async {
    final real = TextEditingController(text: r.entry?.realName.isNotEmpty == true ? r.entry!.realName : r.serverName);
    final alias = TextEditingController(
        text: r.entry?.realName.isNotEmpty == true
            ? r.serverName
            : PortfolioAliasService.defaultAlias(_rows.map((x) => x.serverName)));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AliasDialog(realCtrl: real, aliasCtrl: alias, title: 'Bí danh danh mục'),
    );
    if (ok == true) await _apply(r, realName: real.text, alias: alias.text);
  }

  Future<void> _link(_Row r, RadarPerson p) async {
    await _svc.link(r.id, p.key);
    final real = r.entry?.realName.isNotEmpty == true ? r.entry!.realName : r.serverName;
    await _apply(r, realName: real, alias: p.alias);
  }

  Future<void> _reject(_Row r, RadarPerson p) async {
    await _svc.reject(r.id, p.key);
    r.entry = await _svc.entry(r.id);
    setState(() {});
  }

  Future<void> _unlink(_Row r) async {
    await _svc.unlink(r.id);
    r.entry = await _svc.entry(r.id);
    setState(() {});
  }

  Future<void> _saveConnection({bool off = false}) async {
    try {
      await _svc.saveConnection(off ? '' : _urlCtrl.text, off ? '' : _tokenCtrl.text);
      if (mounted) _snack(off ? 'Đã tắt comm-radar.' : 'Đã lưu kết nối.');
      await _load();
    } on AliasException catch (e) {
      _snack(e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.darkBg,
      appBar: const FwAppBar(title: 'Bí danh danh mục', showBack: true, showSearch: false),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppColors.brandPrimary))
          : _error != null
              ? Center(child: TextButton(onPressed: _load, child: Text('$_error Thử lại')))
              : AbsorbPointer(
                  absorbing: _busy,
                  child: RefreshIndicator(
                    onRefresh: _load,
                    child: ListView(
                      padding: const EdgeInsets.all(AppSpacing.lg),
                      children: [
                        const _Hint(
                            'Tên thật (vd tên khách) chỉ lưu trên máy này. Finwealth, Mr.Wealth và MCP chỉ nhận bí danh. '
                            'Mở trên web hay máy khác sẽ chỉ thấy bí danh.'),
                        const SizedBox(height: AppSpacing.md),
                        for (final r in _rows) _rowCard(r),
                        if (_rows.isEmpty)
                          const _Hint('Chưa có danh mục nào. Lưu danh mục trong Trình giả lập Margin trước.'),
                        const SizedBox(height: AppSpacing.lg),
                        _radarCard(),
                      ],
                    ),
                  ),
                ),
    );
  }

  Widget _rowCard(_Row r) {
    final real = r.entry?.realName ?? '';
    final person = (r.entry?.personKey ?? '').isEmpty ? null : _table.person(r.entry!.personKey);
    final lost = (r.entry?.personKey ?? '').isNotEmpty && person == null && _conn.enabled && _radarError == null;
    final sug = _svc.suggestion(r.entry, real, _table, _matches);
    final pending = real.isNotEmpty && _matches[PortfolioAliasService.fold(real)]?.by == 'pending';
    final outOfSync = person != null &&
        PortfolioAliasService.fold(person.alias) != PortfolioAliasService.fold(r.serverName) &&
        !RegExp('^${RegExp.escape(person.alias)} \\(\\d+\\)\$').hasMatch(r.serverName);
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.darkSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.darkBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Text(real.isNotEmpty ? real : r.serverName,
                  style: const TextStyle(color: AppColors.darkTextPrimary, fontSize: 15, fontWeight: FontWeight.w700)),
            ),
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.darkTextMuted),
              tooltip: 'Đặt tên thật và bí danh',
              onPressed: () => _edit(r),
            ),
          ]),
          Text(
            real.isNotEmpty
                ? 'Finwealth thấy: ${r.serverName}'
                : 'Finwealth đang thấy đúng tên này. Nếu là tên thật, bấm bút chì để đặt bí danh.',
            style: TextStyle(color: real.isNotEmpty ? AppColors.darkTextMuted : AppColors.warningDark, fontSize: 12),
          ),
          if (_conn.enabled && _radarError == null) ...[
            const SizedBox(height: AppSpacing.sm),
            if (person != null)
              Row(children: [
                Expanded(
                  child: Text('Nối comm-radar: ${person.alias}',
                      style: const TextStyle(color: AppColors.darkTextSecondary, fontSize: 12)),
                ),
                if (outOfSync) TextButton(onPressed: () => _link(r, person), child: const Text('Cập nhật')),
                TextButton(onPressed: () => _unlink(r), child: const Text('Bỏ nối')),
              ])
            else if (lost)
              Row(children: [
                const Expanded(
                    child: Text('Người đã nối không còn bên comm-radar',
                        style: TextStyle(color: AppColors.warningDark, fontSize: 12))),
                TextButton(onPressed: () => _unlink(r), child: const Text('Bỏ nối')),
              ])
            else if (sug != null)
              Row(children: [
                Expanded(
                  child: Text('Gợi ý: ${sug.alias}',
                      style: const TextStyle(color: AppColors.darkTextSecondary, fontSize: 12)),
                ),
                TextButton(onPressed: () => _link(r, sug), child: const Text('Đúng')),
                TextButton(onPressed: () => _reject(r, sug), child: const Text('Không phải')),
              ])
            else ...[
              if (pending)
                const Text('comm-radar đang xem tên này, mở lại sau ít phút.',
                    style: TextStyle(color: AppColors.darkTextMuted, fontSize: 12)),
              if (_table.people.isNotEmpty)
                DropdownButton<String>(
                  isExpanded: true,
                  dropdownColor: AppColors.darkSurfaceElevated,
                  hint: const Text('Nối với người bên comm-radar…',
                      style: TextStyle(color: AppColors.darkTextMuted, fontSize: 13)),
                  items: [
                    for (final p in _table.people)
                      DropdownMenuItem(
                          value: p.key,
                          child: Text(p.alias, style: const TextStyle(color: AppColors.darkTextPrimary, fontSize: 13))),
                  ],
                  onChanged: (key) {
                    final p = key == null ? null : _table.person(key);
                    if (p != null) _link(r, p);
                  },
                ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _radarCard() {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.lg),
      decoration: BoxDecoration(
        color: AppColors.darkSurface,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.darkBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('comm-radar (tuỳ chọn)',
              style: TextStyle(color: AppColors.darkTextPrimary, fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            !_conn.enabled
                ? 'Chỉ cần nếu bạn có comm-radar riêng: danh mục sẽ dùng chung bí danh với các dự án khác.'
                : _radarError != null
                    ? 'Lỗi: $_radarError'
                    : 'Đã kết nối: ${_table.people.length} người. Token …${_conn.tokenTail}.',
            style:
                TextStyle(color: _radarError != null ? AppColors.warningDark : AppColors.darkTextMuted, fontSize: 12),
          ),
          const SizedBox(height: AppSpacing.sm),
          _field(_urlCtrl, 'Địa chỉ bảng bí danh (…/internal/aliases)'),
          const SizedBox(height: AppSpacing.sm),
          _field(_tokenCtrl, _conn.enabled ? 'Token (để trống = giữ token cũ)' : 'Token đọc bảng bí danh',
              obscure: true),
          const SizedBox(height: AppSpacing.sm),
          Row(children: [
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: AppColors.brandPrimary),
              onPressed: () => _saveConnection(),
              child: const Text('Lưu kết nối'),
            ),
            const SizedBox(width: AppSpacing.sm),
            if (_conn.url.isNotEmpty) TextButton(onPressed: () => _saveConnection(off: true), child: const Text('Tắt')),
          ]),
        ],
      ),
    );
  }

  Widget _field(TextEditingController c, String hint, {bool obscure = false}) => TextField(
        controller: c,
        obscureText: obscure,
        autocorrect: false,
        style: const TextStyle(color: Colors.white, fontSize: 13),
        decoration: InputDecoration(
          isDense: true,
          hintText: hint,
          hintStyle: const TextStyle(color: Colors.white38, fontSize: 13),
          enabledBorder: OutlineInputBorder(
              borderSide: const BorderSide(color: Colors.white24), borderRadius: BorderRadius.circular(8)),
          focusedBorder: OutlineInputBorder(
              borderSide: const BorderSide(color: AppColors.brandPrimaryDark), borderRadius: BorderRadius.circular(8)),
        ),
      );
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;
  @override
  Widget build(BuildContext context) =>
      Text(text, style: const TextStyle(color: AppColors.darkTextMuted, fontSize: 12.5));
}

/// Hộp thoại hai ô: tên thật (chỉ trên máy) + bí danh gửi Finwealth. Dùng chung với Trình giả lập Margin.
class AliasDialog extends StatefulWidget {
  const AliasDialog({super.key, required this.realCtrl, required this.aliasCtrl, required this.title});
  final TextEditingController realCtrl;
  final TextEditingController aliasCtrl;
  final String title;

  @override
  State<AliasDialog> createState() => _AliasDialogState();
}

class _AliasDialogState extends State<AliasDialog> {
  String? _err;

  InputDecoration _dec(String label, String hint) => InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: const TextStyle(color: Colors.white70),
        hintStyle: const TextStyle(color: Colors.white38),
        enabledBorder: OutlineInputBorder(
            borderSide: const BorderSide(color: Colors.white24), borderRadius: BorderRadius.circular(8)),
        focusedBorder: OutlineInputBorder(
            borderSide: const BorderSide(color: AppColors.brandPrimaryDark), borderRadius: BorderRadius.circular(8)),
      );

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: AppColors.darkSurface,
      title: Text(widget.title, style: const TextStyle(color: Colors.white)),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: widget.realCtrl,
            autofocus: true,
            style: const TextStyle(color: Colors.white),
            decoration: _dec('Tên thật (chỉ lưu trên máy này)', 'vd: Cô Lan HSC'),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: widget.aliasCtrl,
            maxLength: PortfolioAliasService.maxAlias,
            style: const TextStyle(color: Colors.white),
            decoration: _dec('Bí danh gửi Finwealth và Mr.Wealth', 'vd: Danh mục 1'),
          ),
          if (_err != null)
            Align(
              alignment: Alignment.centerLeft,
              child: Text(_err!, style: const TextStyle(color: AppColors.dangerDark, fontSize: 12)),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: const Text('Huỷ', style: TextStyle(color: Colors.white54)),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(backgroundColor: AppColors.brandPrimaryDark),
          onPressed: () {
            if (widget.realCtrl.text.trim().isEmpty) {
              setState(() => _err = 'Nhập tên thật');
              return;
            }
            final err = PortfolioAliasService.validateAlias(widget.aliasCtrl.text, realName: widget.realCtrl.text);
            if (err != null) {
              setState(() => _err = err);
              return;
            }
            Navigator.pop(context, true);
          },
          child: const Text('Lưu'),
        ),
      ],
    );
  }
}
