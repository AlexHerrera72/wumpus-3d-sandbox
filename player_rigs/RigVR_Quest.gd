class_name RigVR_Quest
extends XROrigin3D
## Sistema Multi-Camara: RigVR_Quest (Modo 3 - Realidad Virtual 3D OpenXR)
## Experiencia 3D estereoscopica tipo maqueta fisica (tabletop roomscale):
##   - Escala automatica del mundo (~1.35 m de ancho fisico) para caminar 360 grados
##     alrededor del tablero sin necesidad de rotar la mazmorra.
##   - Puntero laser suavizado con filtro paso-bajo (cero temblor de mano) + reticula 3D.
##   - Locomocion suave con joystick izquierdo (relativa a la mirada) para caminar sentado
##     o en espacios pequenos + ajuste de altura con joystick derecho.
##   - Paleta flotante 3D interactiva (pulsando Boton A/X izquierdo) operable con laser.
##   - Gatillo derecho: Colocar / Pulsar boton 3D | Grip derecho: Borrado rapido.

const VRWristPanelScript = preload("res://ui_xai/VR_WristPanel3D.gd")

const TARGET_TABLETOP_METERS: float = 1.35
const TABLE_HEIGHT_STAGE_METERS: float = 0.85
const TABLE_DROP_LOCAL_METERS: float = 0.68
const STAND_BACK_METERS: float = 1.05
const WALK_SPEED_METERS: float = 1.45
const ELEVATION_SPEED_METERS: float = 0.75
const LASER_SMOOTH_HZ: float = 24.0

const VR_PALETTE_WIDTH_M: float = 0.68
const VR_PALETTE_HEIGHT_M: float = 0.44

const PALETTE_ACTIONS: Array[Dictionary] = [
	{"label": "◉ Pozo", "kind": "TOOL", "val": GameConstants.GodTool.TOGGLE_PIT},
	{"label": "▲ Wumpus", "kind": "TOOL", "val": GameConstants.GodTool.TOGGLE_WUMPUS},
	{"label": "■ Muro", "kind": "TOOL", "val": GameConstants.GodTool.TOGGLE_WALL},
	{"label": "◆ Oro", "kind": "TOOL", "val": GameConstants.GodTool.MOVE_GOLD},
	{"label": "◎ Portal", "kind": "TOOL", "val": GameConstants.GodTool.TOGGLE_PORTAL},
	{"label": "▤ Escalera", "kind": "TOOL", "val": GameConstants.GodTool.TOGGLE_STAIRS},
	{"label": "↗ Flecha", "kind": "TOOL", "val": GameConstants.GodTool.TOGGLE_ARROW},
	{"label": "✕ Borrar", "kind": "TOOL", "val": GameConstants.GodTool.CLEAR_CELL},
	{"label": "+ Piso", "kind": "FLOOR_ADD", "val": 0},
	{"label": "- Piso", "kind": "FLOOR_REM", "val": 0},
	{"label": "▼ Piso", "kind": "FLOOR_STEP", "val": -1},
	{"label": "▲ Piso", "kind": "FLOOR_STEP", "val": 1},
	{"label": "▶ / ⏸", "kind": "SIM", "val": "TOGGLE_PAUSE"},
	{"label": "■ Stop", "kind": "SIM", "val": "RESET"},
	{"label": "↺ Mapa", "kind": "DEFAULT_MAP", "val": 0},
	{"label": "⌖ Centrar", "kind": "RECENTER", "val": 0}
]

var xr_camera: XRCamera3D
var right_controller: XRController3D
var left_controller: XRController3D
var wrist_panel: Node3D

var is_active_rig: bool = false
var _grid_size: Vector2i = GameConstants.DEFAULT_GRID_SIZE
var _active_tool: GameConstants.GodTool = GameConstants.GodTool.TOGGLE_PIT
var _hovered_cell: Vector2i = Vector2i.ZERO
var _is_hover_valid: bool = false

# Laser suavizado y reticula 3D
var _laser_mesh_inst: MeshInstance3D
var _laser_immediate: ImmediateMesh
var _laser_mat: StandardMaterial3D
var _reticle_mesh: MeshInstance3D
var _smooth_ray_origin: Vector3 = Vector3.ZERO
var _smooth_ray_dir: Vector3 = Vector3.FORWARD
var _laser_initialized: bool = false

# Paleta 3D flotante interactiva para VR (cero dependencia de CanvasLayer 2D)
var _palette_root: Node3D
var _palette_viewport: SubViewport
var _palette_quad: MeshInstance3D
var _palette_buttons: Array[Button] = []
var _palette_open: bool = false
var _hovered_palette_idx: int = -1

func _ready() -> void:
	_build_xr_nodes()
	_build_vr_floating_palette()
	_position_in_front_of_tabletop()

	EventBus.god_tool_changed.connect(_on_god_tool_changed)
	EventBus.world_truth_changed.connect(_on_world_truth_changed)
	EventBus.menu_drawer_toggled.connect(_on_menu_drawer_toggled)
	EventBus.vr_recenter_requested.connect(recenter_to_tabletop)

func _build_xr_nodes() -> void:
	scale = Vector3.ONE
	xr_camera = XRCamera3D.new()
	xr_camera.name = "XRCamera3D"
	xr_camera.position = Vector3(0.0, 1.65, 0.0)
	xr_camera.near = 0.005
	xr_camera.far = 260.0
	add_child(xr_camera)

	right_controller = XRController3D.new()
	right_controller.name = "RightHandController"
	right_controller.tracker = &"right_hand"
	right_controller.pose = &"aim"
	right_controller.button_pressed.connect(_on_right_controller_button_pressed)
	right_controller.button_released.connect(_on_right_controller_button_released)
	add_child(right_controller)
	_attach_controller_wand_visual(right_controller, Color(0.24, 0.68, 0.98))

	_laser_immediate = ImmediateMesh.new()
	_laser_mesh_inst = MeshInstance3D.new()
	_laser_mesh_inst.name = "LaserBeam3D"
	_laser_mesh_inst.mesh = _laser_immediate
	_laser_mat = StandardMaterial3D.new()
	_laser_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_laser_mat.albedo_color = Color(0.32, 0.88, 1.0)
	_laser_mesh_inst.material_override = _laser_mat
	add_child(_laser_mesh_inst)

	_reticle_mesh = MeshInstance3D.new()
	_reticle_mesh.name = "LaserReticle3D"
	var sphere: SphereMesh = SphereMesh.new()
	sphere.radius = 0.14
	sphere.height = 0.28
	_reticle_mesh.mesh = sphere
	var ret_mat: StandardMaterial3D = StandardMaterial3D.new()
	ret_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ret_mat.albedo_color = Color(0.35, 0.95, 1.0)
	_reticle_mesh.material_override = ret_mat
	_reticle_mesh.visible = false
	add_child(_reticle_mesh)

	left_controller = XRController3D.new()
	left_controller.name = "LeftHandController"
	left_controller.tracker = &"left_hand"
	left_controller.pose = &"grip"
	left_controller.button_pressed.connect(_on_left_controller_button_pressed)
	left_controller.button_released.connect(_on_left_controller_button_released)
	add_child(left_controller)
	_attach_controller_wand_visual(left_controller, Color(0.55, 0.60, 0.70))

	wrist_panel = VRWristPanelScript.new()
	wrist_panel.name = "VR_WristPanel3D"
	left_controller.add_child(wrist_panel)

func _attach_controller_wand_visual(ctrl: XRController3D, accent_color: Color) -> void:
	var handle: MeshInstance3D = MeshInstance3D.new()
	handle.name = "WandMesh"
	var cyl: CylinderMesh = CylinderMesh.new()
	cyl.top_radius = 0.014
	cyl.bottom_radius = 0.019
	cyl.height = 0.12
	handle.mesh = cyl
	handle.rotation_degrees = Vector3(72.0, 0.0, 0.0)
	handle.position = Vector3(0.0, -0.02, 0.03)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.14, 0.15, 0.18)
	mat.roughness = 0.55
	handle.material_override = mat
	ctrl.add_child(handle)

	var tip: MeshInstance3D = MeshInstance3D.new()
	tip.name = "WandTip"
	var tip_mesh: SphereMesh = SphereMesh.new()
	tip_mesh.radius = 0.013
	tip_mesh.height = 0.026
	tip.mesh = tip_mesh
	tip.position = Vector3(0.0, 0.0, -0.02)
	var tip_mat: StandardMaterial3D = StandardMaterial3D.new()
	tip_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tip_mat.albedo_color = accent_color
	tip.material_override = tip_mat
	ctrl.add_child(tip)

func _build_vr_floating_palette() -> void:
	_palette_root = Node3D.new()
	_palette_root.name = "VRFloatingPalette3D"
	_palette_root.visible = false
	add_child(_palette_root)

	_palette_viewport = SubViewport.new()
	_palette_viewport.name = "VRPaletteSubViewport"
	_palette_viewport.size = Vector2i(680, 440)
	_palette_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_palette_viewport.transparent_bg = true
	_palette_root.add_child(_palette_viewport)

	var panel: PanelContainer = PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	var sb: StyleBoxFlat = StyleBoxFlat.new()
	sb.bg_color = Color(0.068, 0.072, 0.088, 0.94)
	sb.border_color = Color(1.0, 1.0, 1.0, 0.22)
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(14)
	sb.content_margin_left = 14.0
	sb.content_margin_right = 14.0
	sb.content_margin_top = 14.0
	sb.content_margin_bottom = 14.0
	panel.add_theme_stylebox_override("panel", sb)
	_palette_viewport.add_child(panel)

	var grid: GridContainer = GridContainer.new()
	grid.columns = 4
	grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	grid.add_theme_constant_override("h_separation", 10)
	grid.add_theme_constant_override("v_separation", 10)
	panel.add_child(grid)

	_palette_buttons.clear()
	for entry: Dictionary in PALETTE_ACTIONS:
		var btn: Button = Button.new()
		btn.text = String(entry["label"])
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.size_flags_vertical = Control.SIZE_EXPAND_FILL
		btn.add_theme_font_size_override("font_size", 20)
		btn.add_theme_color_override("font_color", Color(0.97, 0.98, 1.0))
		grid.add_child(btn)
		_palette_buttons.append(btn)

	_palette_quad = MeshInstance3D.new()
	_palette_quad.name = "VRPaletteQuad3D"
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(VR_PALETTE_WIDTH_M, VR_PALETTE_HEIGHT_M)
	_palette_quad.mesh = quad
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_texture = _palette_viewport.get_texture()
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	_palette_quad.material_override = mat
	_palette_root.add_child(_palette_quad)
	_refresh_palette_styles()

func _refresh_palette_styles() -> void:
	for idx: int in range(_palette_buttons.size()):
		var btn: Button = _palette_buttons[idx]
		var entry: Dictionary = PALETTE_ACTIONS[idx]
		var is_active_tool: bool = (String(entry["kind"]) == "TOOL" and int(entry["val"]) == int(_active_tool))
		var is_hovered: bool = (idx == _hovered_palette_idx)
		var bg: Color = Color(0.115, 0.120, 0.145, 0.96)
		var brd: Color = Color(1.0, 1.0, 1.0, 0.16)
		if is_active_tool:
			bg = Color(0.145, 0.388, 0.922, 1.0)
			brd = Color(0.55, 0.80, 1.0, 0.95)
		elif is_hovered:
			bg = Color(0.20, 0.24, 0.34, 0.98)
			brd = Color(0.38, 0.78, 1.0, 0.95)
		var sb: StyleBoxFlat = StyleBoxFlat.new()
		sb.bg_color = bg
		sb.border_color = brd
		sb.set_border_width_all(2)
		sb.set_corner_radius_all(8)
		btn.add_theme_stylebox_override("normal", sb)

func _position_in_front_of_tabletop() -> void:
	scale = Vector3.ONE
	var board_span: float = float(maxi(_grid_size.x, _grid_size.y)) * GameConstants.CELL_SIZE
	world_scale = clampf(board_span / TARGET_TABLETOP_METERS, 5.5, 14.0)
	XRServer.world_scale = world_scale

	var center_x: float = float(_grid_size.x - 1) * GameConstants.CELL_SIZE * 0.5
	var center_z: float = float(_grid_size.y - 1) * GameConstants.CELL_SIZE * 0.5

	var is_stage_space: bool = true
	var xr_iface: XRInterface = XRServer.find_interface("OpenXR")
	if xr_iface != null and xr_iface.is_initialized():
		is_stage_space = (xr_iface.get_play_area_mode() == XRInterface.XR_PLAY_AREA_STAGE)

	var origin_y: float = -TABLE_HEIGHT_STAGE_METERS * world_scale if is_stage_space else TABLE_DROP_LOCAL_METERS * world_scale
	position = Vector3(center_x, origin_y, center_z + STAND_BACK_METERS * world_scale)
	rotation = Vector3.ZERO

func recenter_to_tabletop() -> void:
	_position_in_front_of_tabletop()
	EventBus.ui_notification_requested.emit("Vista VR centrada sobre la maqueta 3D.", false)

func set_rig_active(active: bool) -> void:
	is_active_rig = active
	visible = active
	current = active
	if xr_camera != null:
		xr_camera.current = active
	if active:
		_position_in_front_of_tabletop()
		_laser_initialized = false

func _on_god_tool_changed(new_tool: GameConstants.GodTool) -> void:
	_active_tool = new_tool
	_refresh_palette_styles()

func _on_world_truth_changed(truth_snapshot: Dictionary) -> void:
	var new_size: Vector2i = truth_snapshot.get("grid_size", GameConstants.DEFAULT_GRID_SIZE) as Vector2i
	if new_size != _grid_size:
		_grid_size = new_size
		_position_in_front_of_tabletop()

func _on_menu_drawer_toggled() -> void:
	if not is_active_rig:
		return
	_palette_open = not _palette_open
	_palette_root.visible = _palette_open
	if _palette_open:
		_place_palette_in_front_of_user()
	else:
		_hovered_palette_idx = -1
		_refresh_palette_styles()

func _place_palette_in_front_of_user() -> void:
	if xr_camera == null or _palette_root == null:
		return
	var cam_pos_local: Vector3 = xr_camera.position
	var cam_fwd_local: Vector3 = -xr_camera.transform.basis.z
	cam_fwd_local.y = 0.0
	if cam_fwd_local.length_squared() < 0.001:
		cam_fwd_local = Vector3.FORWARD
	cam_fwd_local = cam_fwd_local.normalized()
	var cam_right_local: Vector3 = cam_fwd_local.cross(Vector3.UP).normalized()
	# Colocar paleta a ~0.95 m frente-izquierda a altura comoda sin tapar el tablero
	_palette_root.position = cam_pos_local + cam_fwd_local * 0.92 - cam_right_local * 0.34 + Vector3(0.0, -0.18, 0.0)
	_palette_root.look_at(to_global(cam_pos_local), Vector3.UP)
	_palette_root.rotate_y(PI)

func _process(delta: float) -> void:
	if not is_active_rig or right_controller == null:
		return

	_process_vr_walkaround_locomotion(delta)
	_process_smoothed_laser_and_targeting(delta)

func _process_vr_walkaround_locomotion(delta: float) -> void:
	# Joystick izquierdo: desplazamiento 6DoF horizontal suave alrededor del mapa (relativo a la cabeza)
	if left_controller != null and xr_camera != null:
		var move_vec: Vector2 = left_controller.get_vector2("primary")
		if move_vec.length() > 0.14:
			var head_fwd: Vector3 = -xr_camera.global_transform.basis.z
			head_fwd.y = 0.0
			if head_fwd.length_squared() > 0.0001:
				head_fwd = head_fwd.normalized()
				var head_right: Vector3 = head_fwd.cross(Vector3.UP).normalized()
				var world_move: Vector3 = (head_right * move_vec.x + head_fwd * move_vec.y) * WALK_SPEED_METERS * world_scale * delta
				position += world_move

	# Joystick derecho: Y ajusta altura de la mesa; X orbita suavemente alrededor del centro del tablero
	if right_controller != null:
		var aux_vec: Vector2 = right_controller.get_vector2("primary")
		if absf(aux_vec.y) > 0.18:
			position.y = clampf(position.y - aux_vec.y * ELEVATION_SPEED_METERS * world_scale * delta, -1.6 * world_scale, 1.5 * world_scale)
		if absf(aux_vec.x) > 0.22:
			var center_x: float = float(_grid_size.x - 1) * GameConstants.CELL_SIZE * 0.5
			var center_z: float = float(_grid_size.y - 1) * GameConstants.CELL_SIZE * 0.5
			var pivot: Vector3 = Vector3(center_x, position.y, center_z)
			var angle_delta: float = -aux_vec.x * deg_to_rad(68.0) * delta
			var offset_xz: Vector3 = position - pivot
			offset_xz = offset_xz.rotated(Vector3.UP, angle_delta)
			position = pivot + offset_xz
			rotate_y(angle_delta)

func _process_smoothed_laser_and_targeting(delta: float) -> void:
	var raw_origin: Vector3 = right_controller.global_position
	var raw_dir: Vector3 = -right_controller.global_transform.basis.z.normalized()
	if not _laser_initialized:
		_smooth_ray_origin = raw_origin
		_smooth_ray_dir = raw_dir
		_laser_initialized = true
	else:
		var alpha: float = clampf(1.0 - exp(-LASER_SMOOTH_HZ * delta), 0.0, 1.0)
		_smooth_ray_origin = _smooth_ray_origin.lerp(raw_origin, alpha)
		_smooth_ray_dir = _smooth_ray_dir.lerp(raw_dir, alpha).normalized()

	var hit_world: Vector3 = _smooth_ray_origin + _smooth_ray_dir * (2.6 * world_scale)
	var show_reticle: bool = false

	# 1. Prioridad: comprobar interseccion con la paleta 3D flotante si esta abierta
	var prev_pal_idx: int = _hovered_palette_idx
	_hovered_palette_idx = -1
	if _palette_open and _palette_quad != null:
		var pal_hit: Dictionary = _raycast_floating_palette(_smooth_ray_origin, _smooth_ray_dir)
		if bool(pal_hit.get("hit", false)):
			hit_world = pal_hit["world_pos"] as Vector3
			_hovered_palette_idx = int(pal_hit["index"])
			show_reticle = true
			if _is_hover_valid:
				_is_hover_valid = false
				EventBus.cursor_cell_hovered.emit(_hovered_cell, false)

	if _hovered_palette_idx != prev_pal_idx:
		_refresh_palette_styles()

	# 2. Si no apunta a la paleta, apuntar al tablero 3D
	if _hovered_palette_idx < 0:
		var cell: Vector2i = GameConstants.world_ray_to_grid(_smooth_ray_origin, _smooth_ray_dir, _grid_size)
		var valid: bool = (cell != Vector2i(-1, -1)) and GameConstants.is_gameplay_active
		if valid:
			var cell_board_local: Vector3 = GameConstants.grid_to_world(cell, 0.08)
			hit_world = GameConstants.board_global_transform * cell_board_local
			show_reticle = true
		if cell != _hovered_cell or valid != _is_hover_valid:
			_hovered_cell = cell
			_is_hover_valid = valid
			EventBus.cursor_cell_hovered.emit(_hovered_cell, _is_hover_valid)

	var local_start: Vector3 = to_local(_smooth_ray_origin)
	var local_end: Vector3 = to_local(hit_world)
	_draw_laser_line(local_start, local_end)
	if _reticle_mesh != null:
		_reticle_mesh.visible = show_reticle
		_reticle_mesh.position = local_end
		_reticle_mesh.scale = Vector3.ONE * (0.09 / maxf(world_scale * 0.11, 0.4))

func _raycast_floating_palette(ray_origin: Vector3, ray_dir: Vector3) -> Dictionary:
	var quad_xform: Transform3D = _palette_quad.global_transform
	var inv_xform: Transform3D = quad_xform.affine_inverse()
	var local_o: Vector3 = inv_xform * ray_origin
	var local_d: Vector3 = (inv_xform.basis * ray_dir).normalized()
	if absf(local_d.z) < 0.0001:
		return {"hit": false}
	var t: float = -local_o.z / local_d.z
	if t <= 0.0 or t > 4.0:
		return {"hit": false}
	var hit_local: Vector3 = local_o + local_d * t
	var half_w: float = VR_PALETTE_WIDTH_M * 0.5
	var half_h: float = VR_PALETTE_HEIGHT_M * 0.5
	if absf(hit_local.x) > half_w or absf(hit_local.y) > half_h:
		return {"hit": false}
	var u: float = (hit_local.x + half_w) / VR_PALETTE_WIDTH_M
	var v: float = 1.0 - ((hit_local.y + half_h) / VR_PALETTE_HEIGHT_M)
	var col: int = clampi(int(floor(u * 4.0)), 0, 3)
	var row: int = clampi(int(floor(v * 4.0)), 0, 3)
	var idx: int = row * 4 + col
	return {"hit": true, "index": idx, "world_pos": quad_xform * hit_local}

func _trigger_palette_action(idx: int) -> void:
	if idx < 0 or idx >= PALETTE_ACTIONS.size():
		return
	var entry: Dictionary = PALETTE_ACTIONS[idx]
	var kind: String = String(entry["kind"])
	match kind:
		"TOOL":
			EventBus.god_tool_changed.emit(int(entry["val"]) as GameConstants.GodTool)
		"FLOOR_ADD":
			EventBus.floor_add_requested.emit()
		"FLOOR_REM":
			EventBus.floor_remove_requested.emit()
		"FLOOR_STEP":
			EventBus.active_floor_step_requested.emit(int(entry["val"]))
		"SIM":
			EventBus.sim_control_requested.emit(String(entry["val"]))
		"DEFAULT_MAP":
			EventBus.map_reset_default_requested.emit()
		"RECENTER":
			recenter_to_tabletop()

func _draw_laser_line(local_start: Vector3, local_end: Vector3) -> void:
	if _laser_immediate == null:
		return
	_laser_immediate.clear_surfaces()
	_laser_immediate.surface_begin(Mesh.PRIMITIVE_LINES)
	_laser_immediate.surface_add_vertex(local_start)
	_laser_immediate.surface_add_vertex(local_end)
	_laser_immediate.surface_end()

func _on_right_controller_button_pressed(button_name: String) -> void:
	if not is_active_rig:
		return
	if button_name == "ax_button":
		EventBus.vr_input_test_pulse.emit("action_primary", true)
		if GameConstants.is_gameplay_active:
			EventBus.sim_control_requested.emit("TOGGLE_PAUSE")
	elif button_name == "by_button":
		EventBus.vr_input_test_pulse.emit("action_back", true)
		if GameConstants.is_gameplay_active:
			EventBus.sim_control_requested.emit("RESET")
	elif button_name == "trigger_click":
		if _palette_open and _hovered_palette_idx >= 0:
			_trigger_palette_action(_hovered_palette_idx)
		elif GameConstants.is_gameplay_active and _is_hover_valid:
			EventBus.god_action_requested.emit(_hovered_cell, _active_tool)
	elif button_name == "grip_click":
		if GameConstants.is_gameplay_active and _is_hover_valid:
			EventBus.god_action_requested.emit(_hovered_cell, GameConstants.GodTool.CLEAR_CELL)

func _on_right_controller_button_released(button_name: String) -> void:
	if button_name == "ax_button":
		EventBus.vr_input_test_pulse.emit("action_primary", false)
	elif button_name == "by_button":
		EventBus.vr_input_test_pulse.emit("action_back", false)

func _on_left_controller_button_pressed(button_name: String) -> void:
	if not is_active_rig:
		return
	if button_name == "ax_button":
		EventBus.vr_input_test_pulse.emit("action_menu", true)
		if GameConstants.is_gameplay_active:
			EventBus.menu_drawer_toggled.emit()
	elif button_name == "by_button":
		EventBus.vr_input_test_pulse.emit("action_aux", true)
		if GameConstants.is_gameplay_active:
			var next_idx: int = posmod(int(_active_tool) + 1, GameConstants.get_tool_count())
			EventBus.god_tool_changed.emit(next_idx as GameConstants.GodTool)
	elif button_name == "grip_click":
		if GameConstants.is_gameplay_active:
			EventBus.active_floor_switch_requested.emit(-1)

func _on_left_controller_button_released(button_name: String) -> void:
	if button_name == "ax_button":
		EventBus.vr_input_test_pulse.emit("action_menu", false)
	elif button_name == "by_button":
		EventBus.vr_input_test_pulse.emit("action_aux", false)
