class_name VR_WristPanel3D
extends Node3D
## Interfaz Diegetica VR: VR_WristPanel3D
## Panel holografico 3D acoplado al controlador izquierdo (left_hand) en VR OpenXR.
## Muestra estado minimo y limpio (herramienta activa, piso, estado, inventario y bitacora XAI)
## sin etiquetas innecesarias, optimizado para lectura nitida en lentes estereoscopicas.

var _sub_viewport: SubViewport
var _quad_mesh_instance: MeshInstance3D
var _status_label: Label
var _meta_label: Label
var _xai_rtl: RichTextLabel
var _vr_lines: Array[String] = []

var _active_tool_name: String = "Pozo"
var _sim_state_text: String = "PAUSADO"
var _active_floor: int = 0
var _floor_count: int = 1
var _arrows: int = 1
var _has_gold: bool = false

func _ready() -> void:
	# Posicion ergonomica sobre la muneca izquierda en metros reales de espacio XR
	position = Vector3(0.05, 0.075, -0.04)
	rotation_degrees = Vector3(-42.0, 22.0, 0.0)
	_build_wrist_viewport_and_mesh()

	EventBus.sim_state_changed.connect(_on_sim_state_changed)
	EventBus.god_tool_changed.connect(_on_god_tool_changed)
	EventBus.active_floor_changed.connect(_on_active_floor_changed)
	EventBus.agent_inventory_updated.connect(_on_agent_inventory_updated)
	EventBus.xai_rule_triggered.connect(_on_xai_rule_triggered)
	EventBus.xai_cbr_triggered.connect(_on_xai_cbr_triggered)
	_refresh_header()

func _build_wrist_viewport_and_mesh() -> void:
	_sub_viewport = SubViewport.new()
	_sub_viewport.name = "WristSubViewport"
	_sub_viewport.size = Vector2i(560, 360)
	_sub_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_sub_viewport.transparent_bg = true
	add_child(_sub_viewport)

	var bg_panel: PanelContainer = PanelContainer.new()
	bg_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = Color(0.065, 0.070, 0.086, 0.92)
	sb.border_color = Color(1.0, 1.0, 1.0, 0.22)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(12)
	sb.content_margin_left = 14.0
	sb.content_margin_right = 14.0
	sb.content_margin_top = 12.0
	sb.content_margin_bottom = 12.0
	bg_panel.add_theme_stylebox_override("panel", sb)
	_sub_viewport.add_child(bg_panel)

	var vbox: VBoxContainer = VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	bg_panel.add_child(vbox)

	_status_label = Label.new()
	_status_label.text = "▶ PAUSADO  ·  1/1  ·  ◉ Pozo"
	_status_label.add_theme_font_size_override("font_size", 18)
	_status_label.add_theme_color_override("font_color", Color(0.96, 0.98, 1.0))
	vbox.add_child(_status_label)

	_meta_label = Label.new()
	_meta_label.text = "↗ 1  ·  ◆ —   |   Gatillo:+  Grip:-  A:▶  B:■  X:Menu"
	_meta_label.add_theme_font_size_override("font_size", 13)
	_meta_label.add_theme_color_override("font_color", Color(0.56, 0.78, 0.98))
	vbox.add_child(_meta_label)

	var div: ColorRect = ColorRect.new()
	div.custom_minimum_size = Vector2(0.0, 1.0)
	div.color = Color(1.0, 1.0, 1.0, 0.14)
	vbox.add_child(div)

	_xai_rtl = RichTextLabel.new()
	_xai_rtl.bbcode_enabled = true
	_xai_rtl.scroll_following = true
	_xai_rtl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_xai_rtl.add_theme_font_size_override("normal_font_size", 14)
	vbox.add_child(_xai_rtl)

	_quad_mesh_instance = MeshInstance3D.new()
	_quad_mesh_instance.name = "WristQuad3D"
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(0.24, 0.155)
	_quad_mesh_instance.mesh = quad

	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_texture = _sub_viewport.get_texture()
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_quad_mesh_instance.material_override = mat
	add_child(_quad_mesh_instance)

func _refresh_header() -> void:
	if _status_label != null:
		_status_label.text = "%s  ·  P%d/%d  ·  %s" % [
			_sim_state_text, _active_floor + 1, _floor_count, _active_tool_name
		]
	if _meta_label != null:
		_meta_label.text = "↗ %d  ·  ◆ %s   |   Trg:+  Grip:-  A:▶  B:■  IzqA:Menu" % [
			_arrows, "OK" if _has_gold else "—"
		]

func _on_sim_state_changed(new_state: GameConstants.SimState, _status_message: String) -> void:
	_sim_state_text = GameConstants.get_sim_state_display_name(new_state)
	_refresh_header()

func _on_god_tool_changed(new_tool: GameConstants.GodTool) -> void:
	_active_tool_name = GameConstants.get_tool_display_name(new_tool)
	_refresh_header()

func _on_active_floor_changed(active_fl: int, total_floors: int) -> void:
	_active_floor = active_fl
	_floor_count = total_floors
	_refresh_header()

func _on_agent_inventory_updated(arrow_count: int, has_gold: bool) -> void:
	_arrows = arrow_count
	_has_gold = has_gold
	_refresh_header()

func _on_xai_rule_triggered(turn_number: int, rule_code: String, message: String) -> void:
	_push_vr_line("[color=#71717A][T%02d][/color] [b][color=#38BDF8][%s][/color][/b] %s" % [turn_number, rule_code, message])

func _on_xai_cbr_triggered(turn_number: int, similarity: float, chosen_cell: Vector2i, reason: String) -> void:
	_push_vr_line("[color=#71717A][T%02d][/color] [b][color=#60A5FA][RBC %.2f -> %s][/color][/b] %s" % [turn_number, similarity, str(chosen_cell), reason])

func _push_vr_line(line: String) -> void:
	_vr_lines.append(line)
	if _vr_lines.size() > 36:
		_vr_lines.pop_front()
	if _xai_rtl != null:
		_xai_rtl.text = "\n".join(_vr_lines)
