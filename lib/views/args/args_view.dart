library args;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_pickers/pickers.dart';
import 'package:flutter_pickers/style/default_style.dart';
import 'package:get/get.dart';
import 'package:oasx/component/copy_to_config_dialog.dart';
import 'package:oasx/component/task_actions.dart';
import 'package:oasx/service/theme_service.dart';
import 'package:oasx/service/websocket_service.dart';
import 'package:oasx/views/nav/view_nav.dart';
import 'package:oasx/views/overview/overview_view.dart';
import 'package:styled_widget/styled_widget.dart';
import 'dart:convert';
import 'package:expansion_tile_group/expansion_tile_group.dart';
import 'dart:async';

import 'package:oasx/api/api_client.dart';
import 'package:oasx/service/script_service.dart';

import '../../translation/i18n_content.dart';

part './group_view.dart';
part './date_time_picker.dart';
part '../../controller/args/args_controller.dart';

class Args extends StatefulWidget {
  const Args(
      {Key? key, this.scriptName, this.taskName, this.groupDraggable = true})
      : super(key: key);
  final String? scriptName;
  final String? taskName;
  final bool groupDraggable;

  @override
  State<Args> createState() => _ArgsState();
}

class _ArgsState extends State<Args> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<int> _matchingMemberIndices(
      String groupName, GroupsModel groupsModel, String query) {
    final all = List<int>.generate(groupsModel.members.length, (i) => i);
    if (query.isEmpty) return all;
    if (groupName.toLowerCase().contains(query) ||
        groupName.tr.toLowerCase().contains(query)) {
      return all;
    }
    final matched = <int>[];
    for (int i = 0; i < groupsModel.members.length; i++) {
      final m = groupsModel.members[i] as ArgumentModel;
      final desc = m.description ?? '';
      if (m.title.toLowerCase().contains(query) ||
          m.title.tr.toLowerCase().contains(query) ||
          (desc.isNotEmpty &&
              (desc.toLowerCase().contains(query) ||
                  desc.tr.toLowerCase().contains(query)))) {
        matched.add(i);
      }
    }
    return matched;
  }

  @override
  Widget build(BuildContext context) {
    final lowerQuery = _searchQuery.trim().toLowerCase();
    return GetX<ArgsController>(builder: (controller) {
      final navController = Get.find<NavCtrl>();
      final selectedScript = navController.selectedScript.value;
      final selectedTask = navController.selectedMenu.value;

      // 使用传入的 scriptName 或从导航栏获取的
      final effectiveScriptName = widget.scriptName ?? selectedScript;
      final effectiveTaskName = widget.taskName ?? selectedTask;

      // 自动加载配置数据(避免 build 阶段重复请求或失败死循环)
      if (controller.groupsName.value.isEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          controller.ensureLoaded(
              config: effectiveScriptName, task: effectiveTaskName);
        });
      }

      final visibleGroups = <ExpansionTileItem>[];
      for (final name in controller.groupsName.value) {
        final groupsModel = controller.groupsData.value[name];
        if (groupsModel == null) continue;
        final indices = _matchingMemberIndices(name, groupsModel, lowerQuery);
        if (lowerQuery.isNotEmpty && indices.isEmpty) continue;

        visibleGroups.add(
          ExpansionTileItem(
            initiallyExpanded: true,
            isHasTopBorder: false,
            isHasBottomBorder: false,
            backgroundColor: Theme.of(context)
                .colorScheme
                .secondaryContainer
                .withValues(alpha: 0.24),
            borderRadius: const BorderRadius.all(Radius.circular(10)),
            title: <Widget>[
              if (widget.groupDraggable)
                Draggable<Map<String, dynamic>>(
                  data: {
                    'model': TaskItemModel(
                        widget.scriptName ?? selectedScript,
                        widget.taskName ?? selectedTask,
                        '',
                        groupName: name),
                    'source': 'argsViewGroup'
                  },
                  feedback: _buildFeedback(context, name),
                  child: const Icon(Icons.drag_indicator_outlined),
                ),
              Text(name.tr),
              const Spacer(),
              // 调度相关的按钮只出现在 scheduler 分组
              if (name == ArgsController.schedulerGroup)
                ..._schedulerActions(effectiveScriptName, effectiveTaskName),
              // 复制按钮
              IconButton(
                icon: const Icon(Icons.content_copy),
                onPressed: () => _showCopyDialog(context, name),
                tooltip: I18n.copy_to.tr,
              ),
            ].toRow(
                mainAxisAlignment: MainAxisAlignment.start,
                mainAxisSize: MainAxisSize.min),
            children: _children(
              controller,
              effectiveScriptName,
              effectiveTaskName,
              groupsModel,
              indices,
            ),
          ),
        );
      }

      return SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: TextField(
                controller: _searchController,
                onChanged: (v) => setState(() => _searchQuery = v),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: I18n.args_search_hint.tr,
                  prefixIcon: const Icon(Icons.search, size: 18),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  border: const OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(8)),
                  ),
                  suffixIcon: _searchQuery.isEmpty
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.close, size: 16),
                          onPressed: () {
                            _searchController.clear();
                            setState(() => _searchQuery = '');
                          },
                        ),
                ),
              ),
            ),
            if (visibleGroups.isEmpty && lowerQuery.isNotEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(I18n.no_data.tr),
              )
            else
              ExpansionTileGroup(
                spaceBetweenItem: 10,
                children: visibleGroups,
              ),
          ],
        ).constrained(maxWidth: 700, minWidth: 100),
      ).alignment(Alignment.topCenter);
    });
  }

  /// scheduler 分组上的"立即运行 / 稍后运行"按钮
  List<Widget> _schedulerActions(String script, String task) {
    return [
      IconButton(
        icon: const Icon(Icons.flash_on),
        tooltip: I18n.run_now.tr,
        onPressed: () async =>
            showTaskActionResult(await runTaskNow(script, task)),
      ),
      IconButton(
        icon: const Icon(Icons.access_time),
        tooltip: I18n.run_later.tr,
        onPressed: () async =>
            showTaskActionResult(await runTaskLater(script, task)),
      ),
    ];
  }

  List<Widget> _children(
    ArgsController controller,
    String effectiveScriptName,
    String effectiveTaskName,
    GroupsModel groupsModel,
    List<int> memberIndices,
  ) {
    final result = <Widget>[const Divider()];
    for (final i in memberIndices) {
      final member = groupsModel.members[i] as ArgumentModel;
      result.add(ArgumentView(
        key: ValueKey(
            '$effectiveScriptName::$effectiveTaskName::${groupsModel.groupName}::${member.title}'),
        scriptName: widget.scriptName,
        taskName: widget.taskName,
        setArgument: controller.setArgument,
        getGroupName: groupsModel.getGroupName,
        index: i,
      ));
    }
    return result;
  }

  Widget _buildFeedback(BuildContext context, String title) {
    final themeService = Get.find<ThemeService>();
    return Material(
      color: Colors.transparent,
      child: Text(title.tr, style: Theme.of(context).textTheme.titleMedium)
          .decorated(
            color: themeService.isDarkMode
                ? Colors.blueGrey.shade700
                : Colors.blueGrey.shade100,
            borderRadius: BorderRadius.circular(8),
            boxShadow: const [
              BoxShadow(
                color: Colors.black26,
                blurRadius: 6,
                offset: Offset(2, 2),
              ),
            ],
          )
          .width(150)
          .height(30)
          .paddingAll(8)
          .opacity(0.8),
    );
  }

  // 显示复制对话框
  void _showCopyDialog(BuildContext context, String groupName) {
    final navController = Get.find<NavCtrl>();
    showCopyToConfigDialog(
      scriptName: widget.scriptName ?? navController.selectedScript.value,
      taskName: widget.taskName ?? navController.selectedMenu.value,
      groupName: groupName,
    );
  }
}

class ArgumentView extends StatefulWidget {
  final Future<bool> Function(String? config, String? task, String group,
      String argument, String type, dynamic value) setArgument;
  final String Function() getGroupName;
  final int index;
  final String? scriptName;
  final String? taskName;

  const ArgumentView(
      {required this.setArgument,
      required this.getGroupName,
      required this.index,
      Key? key,
      this.scriptName,
      this.taskName})
      : super(key: key);

  @override
  // ignore: library_private_types_in_public_api
  _ArgumentViewState createState() => _ArgumentViewState();
}

/// 数字范围校验 helper（供 UI 和单元测试共用）
String? validateNumericArgument(
  String raw, {
  required bool isInteger,
  dynamic minimum,
  dynamic maximum,
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return I18n.invalid_number.tr;
  final num? parsed =
      isInteger ? int.tryParse(trimmed) : double.tryParse(trimmed);
  if (parsed == null) return I18n.invalid_number.tr;
  if (minimum is num && parsed < minimum) {
    return '${I18n.value_out_of_range.tr} (≥ $minimum)';
  }
  if (maximum is num && parsed > maximum) {
    return '${I18n.value_out_of_range.tr} (≤ $maximum)';
  }
  return null;
}

class _ArgumentViewState extends State<ArgumentView> {
  Timer? timer;
  bool landscape = true;
  TextEditingController? _textController;
  String? _errorText;
  String? _lastSyncedText;

  ArgumentModel get model {
    ArgsController controller = Get.find();
    GroupsModel? groupsModel =
        controller.groupsData.value[widget.getGroupName()];
    return groupsModel!.members[widget.index];
  }

  bool get _isTextType {
    final t = model.type;
    return t == 'string' ||
        t == 'multi_line' ||
        t == 'number' ||
        t == 'integer';
  }

  @override
  void initState() {
    super.initState();
    if (_isTextType) {
      final text = model.value.toString();
      _lastSyncedText = text;
      _textController = TextEditingController(text: text);
    }
  }

  @override
  void didUpdateWidget(covariant ArgumentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_isTextType) {
      final text = model.value.toString();
      if (_textController == null) {
        _textController = TextEditingController(text: text);
        _lastSyncedText = text;
      } else if (_lastSyncedText != text) {
        _textController!.text = text;
        _lastSyncedText = text;
        _errorText = null;
      }
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    timer = null;
    _textController?.dispose();
    _textController = null;
    super.dispose();
  }

  String? _rangeHelperText() {
    final minVal = model.minimum;
    final maxVal = model.maximum;
    if (minVal != null && maxVal != null) return '$minVal ~ $maxVal';
    if (minVal != null) return '≥ $minVal';
    if (maxVal != null) return '≤ $maxVal';
    return null;
  }

  @override
  Widget build(BuildContext context) {
    landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    if (landscape) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: _title(),
          ),
          _form(),
        ],
      ).padding(bottom: 8);
    } else {
      return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [_title(), _form()]).padding(bottom: 8);
    }
  }

  Widget _title() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SelectableText(
        model.title.tr,
        style: Theme.of(context).textTheme.bodyMedium,
      ),
      if (model.description != null && model.description!.isNotEmpty)
        SelectableText(
          model.description!.tr,
          style: Theme.of(context).textTheme.bodySmall,
        ),
    ]);
  }

  Widget _form() {
    return switch (model.type) {
      "boolean" => Checkbox(value: model.value, onChanged: onCheckboxChanged)
          .alignment(Alignment.centerLeft)
          .constrained(width: landscape ? 200 : null),
      "string" => TextFormField(
          controller: _textController,
          decoration: InputDecoration(errorText: _errorText),
          onChanged: (value) {
            timer?.cancel();
            timer = Timer(const Duration(milliseconds: 1000),
                () => onStringChanged(value));
          }).constrained(width: landscape ? 200 : null),
      "multi_line" => TextFormField(
          controller: _textController,
          keyboardType: TextInputType.multiline,
          textInputAction: TextInputAction.newline,
          maxLines: null,
          decoration: InputDecoration(errorText: _errorText),
          onChanged: (value) {
            timer?.cancel();
            timer = Timer(const Duration(milliseconds: 1000),
                () => onStringChanged(value));
          }).constrained(width: landscape ? 200 : null),
      "number" => TextFormField(
          controller: _textController,
          keyboardType: const TextInputType.numberWithOptions(
              decimal: true, signed: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp('[-0-9.]')),
          ],
          decoration: InputDecoration(
            helperText: _rangeHelperText(),
            errorText: _errorText,
          ),
          onChanged: (value) => _onNumericInputChanged(value, isInteger: false),
        ).constrained(width: landscape ? 200 : null),
      "integer" => TextFormField(
          controller: _textController,
          keyboardType: const TextInputType.numberWithOptions(signed: true),
          inputFormatters: [
            FilteringTextInputFormatter.allow(RegExp('[-0-9]')),
          ],
          decoration: InputDecoration(
            helperText: _rangeHelperText(),
            errorText: _errorText,
          ),
          onChanged: (value) => _onNumericInputChanged(value, isInteger: true),
        ).constrained(width: landscape ? 200 : null),
      "enum" => DropdownButton<String>(
          isExpanded: !landscape,
          menuMaxHeight: Get.height * 0.5,
          value: model.value.toString(),
          items: model.enumEnum!
              .map<DropdownMenuItem<String>>((e) => DropdownMenuItem(
                  value: e.toString(),
                  child: Text(
                    e.toString().tr,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ).constrained(width: landscape ? 177 : null)))
              .toList(),
          onChanged: onEnumChanged,
        ),
      "date_time" => DateTimePicker(
          value: model.value,
          onChange: onDateTimeChanged,
        ).constrained(width: landscape ? 200 : null),
      "time_delta" => TimeDeltaPicker(
          value: ensureTimeDeltaString(model.value),
          onChange: onTimeDeltaChanged,
        ).constrained(width: landscape ? 200 : null),
      "time" => TimePicker(
          value: model.value,
          onChange: onTimeChanged,
        ).constrained(width: landscape ? 200 : null),
      _ =>
        Text(model.value.toString()).constrained(width: landscape ? 200 : null)
    };
  }

  void _onNumericInputChanged(String value, {required bool isInteger}) {
    final err = validateNumericArgument(
      value,
      isInteger: isInteger,
      minimum: model.minimum,
      maximum: model.maximum,
    );
    timer?.cancel();
    if (err != null) {
      setState(() => _errorText = err);
      return;
    }
    if (_errorText != null) {
      setState(() => _errorText = null);
    }
    timer = Timer(const Duration(milliseconds: 1000), () {
      if (isInteger) {
        onIntegerChanged(value);
      } else {
        onNumberChanged(value);
      }
    });
  }

  Future<void> _saveArgument(
    String type,
    dynamic newValue, {
    bool isText = false,
  }) async {
    final previous = model.value;
    if (!isText && mounted) {
      setState(() => model.value = newValue);
    }
    final ok = await widget.setArgument(
      widget.scriptName,
      widget.taskName,
      widget.getGroupName(),
      model.title,
      type,
      newValue,
    );
    if (!mounted) {
      if (!ok) {
        model.value = previous;
      } else {
        model.value = newValue;
      }
      return;
    }
    if (ok) {
      setState(() {
        model.value = newValue;
        if (isText) {
          _lastSyncedText = newValue.toString();
          _errorText = null;
        }
      });
      showSavedSnackbar(newValue);
    } else {
      setState(() {
        model.value = previous;
        if (isText) {
          final prevText = previous.toString();
          _lastSyncedText = prevText;
          _textController?.text = prevText;
          _errorText = null;
        }
      });
      showFailedSnackbar(previous);
    }
  }

  void onCheckboxChanged(bool? value) => _saveArgument('boolean', value);

  void onStringChanged(String? value) =>
      _saveArgument('string', value ?? '', isText: true);

  void onNumberChanged(String? value) =>
      _saveArgument('number', value ?? '', isText: true);

  void onIntegerChanged(String? value) =>
      _saveArgument('integer', value ?? '', isText: true);

  void onEnumChanged(String? value) => _saveArgument('enum', value);

  void onDateTimeChanged(String? value) => _saveArgument('date_time', value);

  void onTimeDeltaChanged(String? value) => _saveArgument('time_delta', value);

  void onTimeChanged(String? value) => _saveArgument('time', value);

  void showSavedSnackbar(dynamic value) {
    Get.snackbar(I18n.setting_saved.tr, "$value",
        duration: const Duration(seconds: 1));
  }

  void showFailedSnackbar(dynamic previousValue) {
    Get.snackbar(
      I18n.setting_save_failed.tr,
      "$previousValue",
      duration: const Duration(seconds: 2),
    );
  }
}
