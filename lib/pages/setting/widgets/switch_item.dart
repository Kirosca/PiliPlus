import 'dart:async';

import 'package:PiliPlus/common/widgets/dialog/dialog.dart';
import 'package:PiliPlus/common/widgets/flutter/list_tile.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:material_ui/material_ui.dart' hide ListTile;

class SetSwitchItem extends StatefulWidget {
  final String title;
  final String? subtitle;
  final String setKey;
  final bool defaultVal;
  final ValueChanged<bool>? onChanged;
  final bool needReboot;
  final Widget? leading;
  final void Function(BuildContext context)? onTap;
  final EdgeInsetsGeometry? contentPadding;
  final TextStyle? titleStyle;
  final bool isSplit;

  const SetSwitchItem({
    super.key,
    required this.title,
    this.subtitle,
    required this.setKey,
    this.defaultVal = false,
    this.onChanged,
    this.needReboot = false,
    this.leading,
    this.onTap,
    this.contentPadding,
    this.titleStyle,
    this.isSplit = false,
  });

  @override
  State<SetSwitchItem> createState() => _SetSwitchItemState();
}

class _SetSwitchItemState extends State<SetSwitchItem> {
  late bool val;
  StreamSubscription? _sub;

  void _setVal() {
    val = GStorage.setting.get(widget.setKey, defaultValue: widget.defaultVal);
  }

  void _watchKey() {
    _sub?.cancel();
    _sub = GStorage.setting.watch(key: widget.setKey).listen((event) {
      final newVal = (event.value as bool?) ?? widget.defaultVal;
      if (mounted && newVal != val) {
        setState(() => val = newVal);
      }
    });
  }

  @override
  void didUpdateWidget(SetSwitchItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.setKey != widget.setKey) {
      _setVal();
      _watchKey();
    }
  }

  @override
  void initState() {
    super.initState();
    _setVal();
    _watchKey();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> switchChange([bool? value]) async {
    val = value ?? !val;

    if (val && widget.setKey == SettingBoxKey.badCertificateCallback) {
      val = await showConfirmDialog(
        context: context,
        title: const Text('确定禁用 SSL 证书验证？'),
        content: const Text('禁用容易受到中间人攻击'),
      );
      if (!val) return;
    }

    await GStorage.setting.put(widget.setKey, val);

    widget.onChanged?.call(val);
    if (widget.needReboot) SmartDialog.showToast('重启生效');
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleStyle =
        widget.titleStyle ??
        theme.textTheme.titleMedium!.copyWith(
          color: widget.onTap != null && !val
              ? theme.colorScheme.outline
              : null,
        );
    final subTitleStyle = theme.textTheme.labelMedium!.copyWith(
      color: theme.colorScheme.outline,
    );

    final switchBtn = Transform.scale(
      scale: 0.8,
      alignment: .centerRight,
      child: Switch(
        value: val,
        onChanged: switchChange,
      ),
    );

    Widget child(Widget? trailing) => ListTile(
      contentPadding: widget.contentPadding,
      enabled: widget.onTap == null ? true : val,
      onTap: widget.onTap == null ? switchChange : () => widget.onTap!(context),
      title: Text(widget.title, style: titleStyle),
      subtitle: widget.subtitle != null
          ? Text(widget.subtitle!, style: subTitleStyle)
          : null,
      leading: widget.leading,
      trailing: trailing,
    );

    if (widget.isSplit) {
      return Row(
        children: [
          Expanded(child: child(null)),
          SizedBox(
            height: 25,
            child: VerticalDivider(
              width: 1,
              color: theme.colorScheme.outline.withValues(alpha: .3),
            ),
          ),
          Padding(
            padding: const .only(left: 4, right: 24),
            child: switchBtn,
          ),
        ],
      );
    }

    return child(switchBtn);
  }
}

class SetGroupSwitchItem extends StatefulWidget {
  final String title;
  final String? subtitle;
  final String Function(int enabledCount, int totalCount)? getSubtitle;
  final List<String> setKeys;
  final bool defaultVal;
  final ValueChanged<bool>? onChanged;
  final Widget? leading;
  final EdgeInsetsGeometry? contentPadding;
  final TextStyle? titleStyle;

  const SetGroupSwitchItem({
    super.key,
    required this.title,
    this.subtitle,
    this.getSubtitle,
    required this.setKeys,
    this.defaultVal = true,
    this.onChanged,
    this.leading,
    this.contentPadding,
    this.titleStyle,
  });

  @override
  State<SetGroupSwitchItem> createState() => _SetGroupSwitchItemState();
}

class _SetGroupSwitchItemState extends State<SetGroupSwitchItem> {
  late int _enabledCount;
  StreamSubscription? _sub;

  bool get _isOn => _enabledCount > 0;

  void _syncCount() {
    int count = 0;
    for (final key in widget.setKeys) {
      if (GStorage.setting.get(key, defaultValue: widget.defaultVal) == true) {
        count++;
      }
    }
    _enabledCount = count;
  }

  void _watchKeys() {
    _sub?.cancel();
    final keySet = widget.setKeys.toSet();
    _sub = GStorage.setting.watch().listen((event) {
      if (!keySet.contains(event.key)) return;
      final prev = _enabledCount;
      _syncCount();
      if (mounted && _enabledCount != prev) {
        setState(() {});
      }
    });
  }

  @override
  void initState() {
    super.initState();
    _syncCount();
    _watchKeys();
  }

  @override
  void didUpdateWidget(SetGroupSwitchItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.setKeys != widget.setKeys) {
      _syncCount();
      _watchKeys();
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _switchChange([bool? value]) async {
    final target = value ?? !_isOn;
    await GStorage.setting.putAll({
      for (final key in widget.setKeys) key: target,
    });
    _syncCount();
    widget.onChanged?.call(target);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final titleStyle = widget.titleStyle ?? theme.textTheme.titleMedium!;
    final subTitleStyle = theme.textTheme.labelMedium!.copyWith(
      color: theme.colorScheme.outline,
    );
    final subtitleText =
        widget.getSubtitle?.call(_enabledCount, widget.setKeys.length) ??
        widget.subtitle;

    return ListTile(
      contentPadding: widget.contentPadding,
      onTap: _switchChange,
      title: Text(widget.title, style: titleStyle),
      subtitle: subtitleText != null
          ? Text(subtitleText, style: subTitleStyle)
          : null,
      leading: widget.leading,
      trailing: Transform.scale(
        scale: 0.8,
        alignment: .centerRight,
        child: Switch(
          value: _isOn,
          onChanged: _switchChange,
        ),
      ),
    );
  }
}
