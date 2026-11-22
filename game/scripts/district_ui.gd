extends CanvasLayer

signal preview_requested(prompt: String)
signal confirm_requested
signal fallback_requested
signal retry_requested
signal key_submitted(value: String)
signal offline_requested
signal closed
signal restart_requested
signal menu_closed
signal restart_prompted
signal continue_requested
signal log_requested
signal challenge_chosen(id: String)
signal challenge_list_closed

var _panel: PanelContainer
var _prompt: LineEdit
var _key: LineEdit
var _login: PanelContainer
var _login_submit: Button
var _login_status: Label
var _status: Label
var _preview: RichTextLabel
var _preview_icon: TextureRect
var _send: Button
var _confirm: Button
var _retry: Button
var _fallback: Button
var _balance: Label
var _health: Label
var _projectile_status: Label
var _goal: Label
var _help: Label
var _menu: PanelContainer
var _menu_status: Label
var _menu_resume: Button
var _menu_restart: Button
var _restart_confirming := false
var _end: PanelContainer
var _log_button: Button
var _challenge_list: PanelContainer
var _challenge_rows: VBoxContainer
var _challenge_status: Label
var _challenge_back: Button
var _reading_log := false
var _offer_text := ""
var _log_text := ""
var _interface_font := FontVariation.new()

const INK := Color("e9e4e2")
const MUTED := Color("a5acb9")
const CORAL := Color("f58c7e")
const TEAL := Color("71d7ce")

func _ready() -> void:
	_interface_font.base_font = ThemeDB.get_default_theme().default_font
	_interface_font.fallbacks = [preload("res://assets/fonts/DroidSansFallbackFull.ttf")]
	_build_hud()
	_build_console()
	_build_login()
	_build_end()
	_build_menu()
	_build_challenge_list()

func _style(bg: Color, border: Color, radius: int = 3) -> StyleBoxFlat:
	var s := StyleBoxFlat.new()
	s.bg_color = bg
	s.border_color = border
	s.set_border_width_all(1)
	s.set_corner_radius_all(radius)
	s.content_margin_left = 7
	s.content_margin_right = 7
	s.content_margin_top = 4
	s.content_margin_bottom = 4
	return s

func _label(size: int, color: Color = INK) -> Label:
	var label := Label.new()
	label.add_theme_font_override("font", _interface_font)
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	return label

func _button(caption: String, accent: Color = TEAL) -> Button:
	var button := Button.new()
	button.text = caption
	button.add_theme_font_override("font", _interface_font)
	button.add_theme_font_size_override("font_size", 12)
	button.add_theme_color_override("font_color", INK)
	button.add_theme_color_override("font_hover_color", Color.WHITE)
	button.add_theme_stylebox_override("normal", _style(Color("293341"), accent.darkened(0.35)))
	button.add_theme_stylebox_override("hover", _style(Color("3c4853"), accent))
	button.add_theme_stylebox_override("pressed", _style(Color("182932"), accent))
	button.add_theme_stylebox_override("focus", _style(Color(0, 0, 0, 0), accent))
	return button

func _field(placeholder: String) -> LineEdit:
	var field := LineEdit.new()
	field.placeholder_text = placeholder
	field.add_theme_font_override("font", _interface_font)
	field.add_theme_font_size_override("font_size", 12)
	field.add_theme_color_override("font_color", INK)
	field.add_theme_color_override("font_placeholder_color", MUTED)
	field.add_theme_stylebox_override("normal", _style(Color("111b29"), Color("3b4d59")))
	field.add_theme_stylebox_override("focus", _style(Color("14232e"), TEAL))
	return field

func _build_hud() -> void:
	var hud := Control.new()
	hud.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(hud)
	var top := PanelContainer.new()
	top.position = Vector2(9, 8)
	top.add_theme_stylebox_override("panel", _style(Color(0.07, 0.10, 0.15, 0.85), Color("53616a")))
	hud.add_child(top)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 13)
	top.add_child(row)
	_health = _label(12, CORAL)
	_balance = _label(12, TEAL)
	_health.autowrap_mode = TextServer.AUTOWRAP_OFF
	_balance.autowrap_mode = TextServer.AUTOWRAP_OFF
	row.add_child(_health)
	row.add_child(_balance)
	_projectile_status = _label(10, TEAL)
	_projectile_status.autowrap_mode = TextServer.AUTOWRAP_OFF
	_projectile_status.hide()
	row.add_child(_projectile_status)
	_goal = _label(12)
	_goal.position = Vector2(10, 35)
	_goal.size = Vector2(440, 30)
	hud.add_child(_goal)
	_help = _label(10, MUTED)
	_help.position = Vector2(10, 244)
	_help.size = Vector2(460, 22)
	hud.add_child(_help)

func _build_console() -> void:
	_panel = PanelContainer.new()
	_panel.position = Vector2(45, 20)
	_panel.size = Vector2(390, 230)
	_panel.add_theme_stylebox_override("panel", _style(Color(0.08, 0.08, 0.14, 0.98), Color("aa777d"), 4))
	add_child(_panel)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 4)
	_panel.add_child(column)
	var header := HBoxContainer.new()
	column.add_child(header)
	var title := _label(16, CORAL)
	title.text = "规则骇入  /  CREATOR"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	_log_button = _button("本局日志")
	_log_button.pressed.connect(_toggle_creator_log)
	header.add_child(_log_button)
	var close := _button("关闭", CORAL)
	close.pressed.connect(close_console)
	header.add_child(close)
	var input_row := HBoxContainer.new()
	column.add_child(input_row)
	_prompt = _field("描述要覆写的规则或造物……")
	_prompt.max_length = 420
	_prompt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_prompt.text_submitted.connect(func(_value: String) -> void: _request_preview())
	input_row.add_child(_prompt)
	_send = _button("生成预览")
	_send.pressed.connect(_request_preview)
	input_row.add_child(_send)
	_status = _label(11, MUTED)
	_status.custom_minimum_size.y = 16
	column.add_child(_status)
	_preview_icon = TextureRect.new()
	_preview_icon.custom_minimum_size = Vector2(0, 32)
	_preview_icon.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_preview_icon.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_preview_icon.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	_preview_icon.hide()
	column.add_child(_preview_icon)
	_preview = RichTextLabel.new()
	_preview.add_theme_font_override("normal_font", _interface_font)
	_preview.add_theme_font_size_override("normal_font_size", 12)
	_preview.add_theme_color_override("default_color", INK)
	_preview.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_preview.scroll_active = true
	column.add_child(_preview)
	var actions := HBoxContainer.new()
	column.add_child(actions)
	_confirm = _button("确认覆写", CORAL)
	_confirm.pressed.connect(func() -> void: confirm_requested.emit())
	actions.add_child(_confirm)
	_retry = _button("重试")
	_retry.pressed.connect(func() -> void: retry_requested.emit())
	actions.add_child(_retry)
	_fallback = _button("使用基础照明")
	_fallback.pressed.connect(func() -> void: fallback_requested.emit())
	actions.add_child(_fallback)
	_panel.hide()

func _build_login() -> void:
	_login = PanelContainer.new()
	_login.position = Vector2(95, 62)
	_login.size = Vector2(290, 146)
	_login.add_theme_stylebox_override("panel", _style(Color(0.065, 0.09, 0.14, 0.99), TEAL, 3))
	add_child(_login)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 7)
	_login.add_child(column)
	var title := _label(18, CORAL)
	title.text = "世界覆写"
	column.add_child(title)
	var copy := _label(11, MUTED)
	copy.text = "输入试玩 Key，进入封锁区。"
	column.add_child(copy)
	_key = _field("试玩 Key")
	_key.max_length = 64
	_key.secret = true
	_key.text_submitted.connect(func(_value: String) -> void: _submit_login())
	column.add_child(_key)
	_login_status = _label(11, MUTED)
	_login_status.custom_minimum_size.y = 15
	column.add_child(_login_status)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	column.add_child(buttons)
	_login_submit = _button("进入游戏")
	_login_submit.pressed.connect(_submit_login)
	buttons.add_child(_login_submit)
	var offline_button := _button("离线练习", MUTED)
	offline_button.pressed.connect(func() -> void: offline_requested.emit())
	buttons.add_child(offline_button)
	_login.hide()

func _submit_login() -> void:
	if _login_submit.disabled:
		return
	var value := _key.text.strip_edges()
	if value.is_empty():
		login_status("请先输入试玩 Key。", false)
	else:
		key_submitted.emit(value)

func show_login(value: String = "") -> void:
	_key.text = value
	_login.show()
	login_status("", false)
	_key.grab_focus()

func login_status(message: String, waiting: bool) -> void:
	_login_status.text = message
	_login_submit.disabled = waiting
	_key.editable = not waiting

func close_login() -> void:
	_key.release_focus()
	_key.clear()
	_login.hide()

func _build_end() -> void:
	_end = PanelContainer.new()
	_end.position = Vector2(108, 78)
	_end.size = Vector2(264, 112)
	_end.add_theme_stylebox_override("panel", _style(Color(0.08, 0.08, 0.14, 0.97), TEAL))
	add_child(_end)
	var column := VBoxContainer.new()
	column.alignment = BoxContainer.ALIGNMENT_CENTER
	_end.add_child(column)
	var title := _label(18, TEAL)
	title.text = "封锁通道已解锁"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(title)
	var desc := _label(11, MUTED)
	desc.text = "巡逻执行机已停机。"
	desc.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	column.add_child(desc)
	var restart := _button("重新开始", CORAL)
	restart.pressed.connect(func() -> void: show_menu(true))
	var options := HBoxContainer.new()
	options.alignment = BoxContainer.ALIGNMENT_CENTER
	options.add_theme_constant_override("separation", 8)
	column.add_child(options)
	var explore := _button("继续探索")
	explore.pressed.connect(func() -> void: continue_requested.emit())
	options.add_child(explore)
	options.add_child(restart)
	_end.hide()

func _build_menu() -> void:
	_menu = PanelContainer.new()
	_menu.position = Vector2(89, 83)
	_menu.size = Vector2(302, 105)
	_menu.z_index = 20
	_menu.add_theme_stylebox_override("panel", _style(Color("151d29"), Color("557b80"), 4))
	add_child(_menu)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 8)
	_menu.add_child(column)
	_menu_status = _label(12)
	column.add_child(_menu_status)
	var actions := HBoxContainer.new()
	actions.alignment = BoxContainer.ALIGNMENT_END
	column.add_child(actions)
	_menu_resume = _button("继续游戏", MUTED)
	_menu_resume.pressed.connect(close_menu)
	actions.add_child(_menu_resume)
	_menu_restart = _button("重新开始", CORAL)
	_menu_restart.pressed.connect(func():
		if _restart_confirming:
			restart_requested.emit()
		else:
			show_menu(true)
	)
	actions.add_child(_menu_restart)
	_menu.hide()

func show_menu(confirm_restart: bool = false) -> void:
	_restart_confirming = confirm_restart
	_menu_status.text = "开始新一局会清除本局进度、异常值和已领取内容。" if confirm_restart else "已暂停"
	_menu_resume.text = "取消" if confirm_restart else "继续游戏"
	_menu_restart.text = "确认开始新局" if confirm_restart else "重新开始"
	_menu.show()
	_menu_resume.grab_focus()
	if confirm_restart:
		restart_prompted.emit()

func menu_open() -> bool:
	return _menu.visible

func close_menu() -> void:
	_menu_resume.release_focus()
	_menu_restart.release_focus()
	_menu.hide()
	menu_closed.emit()

func show_restart_error() -> void:
	_menu_status.text = "无法写入本地存档，当前这一局仍在。"

func _build_challenge_list() -> void:
	_challenge_list = PanelContainer.new()
	_challenge_list.position = Vector2(45, 20)
	_challenge_list.size = Vector2(390, 230)
	_challenge_list.add_theme_stylebox_override("panel", _style(Color("151d29"), Color("557b80"), 4))
	add_child(_challenge_list)
	var column := VBoxContainer.new()
	column.add_theme_constant_override("separation", 7)
	_challenge_list.add_child(column)
	var header := HBoxContainer.new()
	column.add_child(header)
	var title := _label(16, TEAL)
	title.text = "挑战档案"
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	header.add_child(title)
	_challenge_back = _button("返回", MUTED)
	_challenge_back.pressed.connect(close_challenge_list)
	header.add_child(_challenge_back)
	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.follow_focus = true
	column.add_child(scroll)
	_challenge_rows = VBoxContainer.new()
	_challenge_rows.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_challenge_rows.add_theme_constant_override("separation", 5)
	scroll.add_child(_challenge_rows)
	_challenge_status = _label(10, MUTED)
	column.add_child(_challenge_status)
	_challenge_status.hide()
	_challenge_list.hide()

func open_challenge_list(records: Array[Dictionary], status: String = "") -> void:
	for old in _challenge_rows.get_children():
		_challenge_rows.remove_child(old)
		old.queue_free()
	for record in records:
		var incoming: bool = record.get("incoming", false)
		var state := "领取" if incoming else ("已通关" if record.completed else "未通关")
		var card := _button("%s  ·  %s" % [record.spec.name, state], CORAL if incoming else TEAL)
		card.alignment = HORIZONTAL_ALIGNMENT_LEFT
		card.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		card.custom_minimum_size.y = 27
		var id := String(record.id)
		card.pressed.connect(func(): challenge_chosen.emit(id))
		_challenge_rows.add_child(card)
		var detail := _label(10, MUTED)
		detail.text = record.description
		detail.autowrap_mode = TextServer.AUTOWRAP_OFF
		detail.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_challenge_rows.add_child(detail)
	set_challenge_status(status if not records.is_empty() or not status.is_empty() else "还没有挑战。")
	_challenge_list.show()
	if not records.is_empty():
		_challenge_rows.get_child(0).grab_focus()
	else:
		_challenge_back.grab_focus()

func set_challenge_status(status: String) -> void:
	_challenge_status.text = status
	_challenge_status.visible = not status.is_empty()

func challenge_list_open() -> bool:
	return _challenge_list.visible

func close_challenge_list() -> void:
	_challenge_list.hide()
	challenge_list_closed.emit()

func _request_preview() -> void:
	var value := _prompt.text.strip_edges()
	if value.is_empty():
		_status.text = "先描述你想创造的东西。"
		return
	preview_requested.emit(value)

func open_console(already_lit: bool) -> void:
	set_preview_icon(null)
	_status.text = "可修改能力、组合造物，或创建一段挑战。" if already_lit else "照亮通道即可开启闸门。"
	_reading_log = false
	_log_button.text = "本局日志"
	_offer_text = ""
	_refresh_creator_details()
	_send.disabled = false
	_confirm.hide()
	_retry.hide()
	_fallback.hide()
	_panel.show()
	_prompt.grab_focus()

func close_console() -> void:
	_panel.hide()
	if get_viewport().gui_get_focus_owner() != null:
		get_viewport().gui_get_focus_owner().release_focus()
	closed.emit()

func console_open() -> bool:
	return _panel.visible

func set_preview_icon(icon: Texture2D) -> void:
	_preview_icon.texture = icon
	_preview_icon.visible = icon != null and not _reading_log

func show_pending() -> void:
	set_preview_icon(null)
	_status.text = "正在生成方案……"
	_offer_text = ""
	_refresh_creator_details()
	_send.disabled = true
	_confirm.hide()
	_retry.hide()
	_fallback.hide()

func show_preview(title: String, details: String, points: int, change: String, remaining: int) -> void:
	_send.disabled = false
	_status.text = "预览  ·  费用 %d 异常值" % points
	if remaining >= 0:
		_status.text += "　试玩剩余 %d 次" % remaining
	_offer_text = "%s\n%s" % [title, details]
	if not change.is_empty():
		_offer_text += "\n已调整：" + change
	_refresh_creator_details()
	_confirm.show()
	_retry.hide()
	_fallback.hide()

func show_error(message: String, can_retry: bool, can_fallback: bool) -> void:
	set_preview_icon(null)
	_send.disabled = false
	_status.text = message
	_offer_text = ""
	_refresh_creator_details()
	_confirm.hide()
	_retry.visible = can_retry
	_fallback.visible = can_fallback

func set_creator_log(context: String, history: Array, trials: Array = []) -> void:
	var lines: PackedStringArray = [context, ""]
	if not trials.is_empty():
		for i in range(trials.size() - 1, -1, -1):
			var trial: Dictionary = trials[i]
			var objectives := {"enemies": "击败", "stages": "关卡", "beacons": "信标"}
			var objective: String = objectives.get(trial.get("objective"), "信标")
			lines.append("%s · %s · %s %d/%d · %.1f 秒" % [str(trial.get("challenge_name", "挑战")), "完成" if trial.get("cleared") else "未完成", objective, int(trial.get("collected", 0)), int(trial.get("total", 0)), float(trial.get("elapsed_ms", 0)) / 1000.0])
		lines.append("")
	var states := {"preview": "已报价", "accepted": "已确认", "declined": "未生成"}
	for i in range(history.size() - 1, -1, -1):
		var entry: Dictionary = history[i]
		var state: String = states.get(entry.get("state"), "记录")
		if entry.get("source") == "delivery":
			state = "已领取" if entry.get("state") == "accepted" else "待领取"
		var title := "%s  ·  %s" % [state, str(entry.get("prompt", ""))]
		lines.append(title)
		var plan: Variant = entry.get("plan")
		if plan is Dictionary:
			lines.append("  %s  /  %d 异常值" % [str(plan.get("name", "覆写")), int(entry.get("cost", 0))])
		elif entry.has("reason"):
			lines.append("  " + str(entry.reason))
	if history.is_empty():
		lines.append("本局还没有覆写记录。")
	_log_text = "\n".join(lines)
	_refresh_creator_details()

func _toggle_creator_log() -> void:
	_reading_log = not _reading_log
	_log_button.text = "返回预览" if _reading_log else "本局日志"
	_refresh_creator_details()
	if _reading_log:
		log_requested.emit()

func _refresh_creator_details() -> void:
	_preview_icon.visible = _preview_icon.texture != null and not _reading_log
	_preview.text = _log_text if _reading_log else _offer_text
	_confirm.disabled = _reading_log

func set_hud(balance: int, health: int, goal: String, help: String, projectile_cooldown: float = -1.0) -> void:
	_balance.text = "异常值  %d" % balance
	_health.text = "生命  %d" % health
	_projectile_status.visible = projectile_cooldown >= 0.0
	if _projectile_status.visible:
		_projectile_status.text = "攻击造物  就绪" if projectile_cooldown <= 0.0 else "攻击造物  %.1f 秒" % (ceilf(projectile_cooldown * 10.0) / 10.0)
	_goal.text = goal
	_help.text = help

func show_end() -> void:
	_panel.hide()
	_end.show()

func close_end() -> void:
	_end.hide()
