class_name RigDeck_Gyro
extends Node3D
## Sistema Multi-Camara: RigDeck_Gyro (Modo 2 - Camara Libre 3D con Giroscopio / Steam Deck / Movil)
## Arquitectura estandar Godot 4 de Gimbal en Primera Persona / Ventana VR:
##   PlayerBody3D (tu posicion fisica en la habitacion alrededor del tablero FIJO)
##    └── YawGimbal3D (rotation.y: mirar izquierda +, mirar derecha -)
##         └── PitchGimbal3D (rotation.x: mirar arriba +, mirar abajo -)
##              └── Camera3D (posicion Vector3.ZERO: tus ojos libres en 3D)
##
## El tablero NUNCA rota ni queda pegado al centro de la pantalla: permanece fijo
## en la habitacion mientras tu miras libremente (giroscopio / stick derecho) y caminas
## fisicamente alrededor de el (stick izquierdo / arrastre tactil).
## Ejes estandar NO invertidos:
##   - Mirar arriba  -> pitch aumenta (+) | Mirar abajo   -> pitch disminuye (-)
##   - Mirar derecha -> yaw disminuye (-) | Mirar izquierda -> yaw aumenta (+)

const IMU_DEADZONE_RAD: float = 0.032
const IMU_BIAS_STATIONARY_LIMIT: float = 0.055
const STICK_DEADZONE: float = 0.14
const MOUSE_CAPTURE_DEADZONE_PX: float = 0.35
const VELOCITY_LOWPASS_HZ: float = 14.0
const GRAVITY_LOWPASS_HZ: float = 7.5
const CAMERA_SMOOTH_HZ: float = 12.0

const GYRO_YAW_SENS: float = 1.0
const GYRO_PITCH_SENS: float = 1.0
const STICK_YAW_SPEED: float = 2.0
const STICK_PITCH_SPEED: float = 1.5
const WALK_MOVE_SPEED: float = 10.5
const MOUSE_YAW_SENS: float = 0.0040
const MOUSE_PITCH_SENS: float = 0.0036
const TOUCH_WALK_ORBIT_SENS: float = 0.0055
const TOUCH_TAP_MAX_MOVE_PX: float = 18.0
const MAX_SINGLE_FRAME_MOUSE_PX: float = 48.0

const MIN_PITCH_RAD: float = deg_to_rad(-82.0)
const MAX_PITCH_RAD: float = deg_to_rad(75.0)
const MIN_EYE_HEIGHT: float = 1.5
const MAX_EYE_HEIGHT: float = 18.0
const HEIGHT_PRESETS: Array[float] = [4.0, 8.2, 13.0]

const DPAD_INITIAL_DELAY: float = 0.22
const DPAD_REPEAT_RATE: float = 0.11

# Jerarquia Gimbal 3D estandar (ojos libres en el espacio, tablero fijo)
var player_body: Node3D
var yaw_gimbal: Node3D
var pitch_gimbal: Node3D
var camera: Camera3D

var is_active_rig: bool = false
var gyro_enabled: bool = true
var _mouse_gyro_captured: bool = false

var _grid_size: Vector2i = GameConstants.DEFAULT_GRID_SIZE
var _active_tool: GameConstants.GodTool = GameConstants.GodTool.TOGGLE_PIT
var _cursor_cell: Vector2i = Vector2i(1, 1)

# Posicion y orientacion objetivo vs suavizada (cero temblor)
var _target_pos: Vector3 = Vector3(5.0, 8.2, 16.5)
var _current_pos: Vector3 = Vector3(5.0, 8.2, 16.5)
var _target_yaw: float = 0.0
var _current_yaw: float = 0.0
var _target_pitch: float = deg_to_rad(-34.0)
var _current_pitch: float = deg_to_rad(-34.0)
var _height_preset_idx: int = 1

# Estado del filtro DSP anti-temblor + fusion Gravedad/Giroscopio
var _gyro_bias: Vector3 = Vector3.ZERO
var _filtered_ang_vel: Vector2 = Vector2.ZERO
var _filtered_up_dir: Vector3 = Vector3(0.0, 0.707, 0.707)
var _has_gravity_lock: bool = false
var _gravity_pitch_offset: float = 0.0

# Sonda opcional de IMU Linux IIO (Steam Deck / handhelds Linux)
var _iio_available: bool = false
var _iio_path_x: String = ""
var _iio_path_y: String = ""
var _iio_path_z: String = ""
var _iio_scale: float = 0.001065

# Control tactil multi-toque (tap coloca, arrastre 1 dedo camina alrededor del tablero, pellizco acerca/aleja)
var _active_touches: Dictionary = {}
var _touch_start_pos: Vector2 = Vector2.ZERO
var _touch_moved_dist: float = 0.0
var _prev_pinch_dist: float = 0.0

# Control de cruceta D-Pad con repeticion fluida
var _dpad_held_dir: Vector2i = Vector2i.ZERO
var _dpad_repeat_timer: float = 0.0
var _r2_was_pressed: bool = false
var _l2_was_pressed: bool = false

func _ready() -> void:
	player_body = Node3D.new()
	player_body.name = "PlayerBody3D"
	add_child(player_body)

	yaw_gimbal = Node3D.new()
	yaw_gimbal.name = "YawGimbal3D"
	player_body.add_child(yaw_gimbal)

	pitch_gimbal = Node3D.new()
	pitch_gimbal.name = "PitchGimbal3D"
	yaw_gimbal.add_child(pitch_gimbal)

	camera = Camera3D.new()
	camera.name = "DeckFreeLookCamera3D"
	camera.fov = 62.0
	camera.near = 0.08
	camera.far = 240.0
	pitch_gimbal.add_child(camera)

	_probe_linux_iio_gyro()
	_reset_view_in_front_of_board(true)

	EventBus.god_tool_changed.connect(_on_god_tool_changed)
	EventBus.world_truth_changed.connect(_on_world_truth_changed)
	EventBus.gyro_recalibrate_requested.connect(recalibrate_gyro)
	EventBus.app_screen_changed.connect(_on_app_screen_changed)
	EventBus.menu_drawer_toggled.connect(_on_menu_drawer_toggled)

func _probe_linux_iio_gyro() -> void:
	if OS.get_name() != "Linux":
		return
	var base_dir: String = "/sys/bus/iio/devices"
	var d: DirAccess = DirAccess.open(base_dir)
	if d == null:
		return
	d.list_dir_begin()
	var entry: String = d.get_next()
	while not entry.is_empty():
		if entry.begins_with("iio:device"):
			var dev_path: String = base_dir.path_join(entry)
			var px: String = dev_path.path_join("in_anglvel_x_raw")
			var py: String = dev_path.path_join("in_anglvel_y_raw")
			var pz: String = dev_path.path_join("in_anglvel_z_raw")
			if FileAccess.file_exists(px) and FileAccess.file_exists(py) and FileAccess.file_exists(pz):
				var test_f: FileAccess = FileAccess.open(px, FileAccess.READ)
				if test_f != null:
					test_f.close()
					_iio_path_x = px
					_iio_path_y = py
					_iio_path_z = pz
					var scale_path: String = dev_path.path_join("in_anglvel_scale")
					if FileAccess.file_exists(scale_path):
						var sf: FileAccess = FileAccess.open(scale_path, FileAccess.READ)
						if sf != null:
							var parsed: float = sf.get_as_text().strip_edges().to_float()
							if parsed > 0.0:
								_iio_scale = parsed
							sf.close()
					_iio_available = true
					break
		entry = d.get_next()
	d.list_dir_end()

func _read_raw_imu_gyro() -> Vector3:
	var native_gyro: Vector3 = Input.get_gyroscope()
	if native_gyro.length_squared() > 0.000001:
		return native_gyro
	if not _iio_available:
		return Vector3.ZERO
	var fx: FileAccess = FileAccess.open(_iio_path_x, FileAccess.READ)
	var fy: FileAccess = FileAccess.open(_iio_path_y, FileAccess.READ)
	var fz: FileAccess = FileAccess.open(_iio_path_z, FileAccess.READ)
	if fx == null or fy == null or fz == null:
		return Vector3.ZERO
	var gx: float = fx.get_as_text().strip_edges().to_float() * _iio_scale
	var gy: float = fy.get_as_text().strip_edges().to_float() * _iio_scale
	var gz: float = fz.get_as_text().strip_edges().to_float() * _iio_scale
	fx.close()
	fy.close()
	fz.close()
	return Vector3(gx, gy, gz)

func _read_raw_gravity() -> Vector3:
	var g: Vector3 = Input.get_gravity()
	if g.length_squared() > 1.0:
		return g
	var acc: Vector3 = Input.get_accelerometer()
	if acc.length_squared() > 1.0:
		return acc
	return Vector3.ZERO

func _board_center() -> Vector3:
	var cx: float = float(_grid_size.x - 1) * GameConstants.CELL_SIZE * 0.5
	var cz: float = float(_grid_size.y - 1) * GameConstants.CELL_SIZE * 0.5
	return Vector3(cx, 0.0, cz)

func _reset_view_in_front_of_board(instant: bool) -> void:
	var center: Vector3 = _board_center()
	var span: float = float(maxi(_grid_size.x, _grid_size.y)) * GameConstants.CELL_SIZE
	_height_preset_idx = 1
	_target_pos = Vector3(center.x, HEIGHT_PRESETS[_height_preset_idx], center.z + span * 0.95)
	_target_yaw = 0.0
	_target_pitch = deg_to_rad(-34.0)
	_gravity_pitch_offset = 0.0
	if instant:
		_current_pos = _target_pos
		_current_yaw = _target_yaw
		_current_pitch = _target_pitch
		_apply_gimbal_transform()

func _apply_gimbal_transform() -> void:
	if player_body != null:
		player_body.position = _current_pos
	if yaw_gimbal != null:
		yaw_gimbal.rotation = Vector3(0.0, _current_yaw, 0.0)
	if pitch_gimbal != null:
		pitch_gimbal.rotation = Vector3(_current_pitch, 0.0, 0.0)

func _set_mouse_gyro_capture(enabled: bool) -> void:
	_mouse_gyro_captured = enabled
	if is_active_rig:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED if enabled else Input.MOUSE_MODE_VISIBLE

func _on_app_screen_changed(screen_name: String) -> void:
	if screen_name != "GAMEPLAY" and _mouse_gyro_captured:
		_set_mouse_gyro_capture(false)

func _on_menu_drawer_toggled() -> void:
	if _mouse_gyro_captured:
		_set_mouse_gyro_capture(false)

func set_rig_active(active: bool) -> void:
	is_active_rig = active
	visible = active
	if camera != null:
		camera.current = active
	if active:
		_set_mouse_gyro_capture(false)
		_filtered_ang_vel = Vector2.ZERO
		_dpad_held_dir = Vector2i.ZERO
		_active_touches.clear()
		EventBus.cursor_cell_hovered.emit(_cursor_cell, true)
	else:
		_mouse_gyro_captured = false

func recalibrate_gyro() -> void:
	_gyro_bias = _read_raw_imu_gyro()
	_filtered_ang_vel = Vector2.ZERO
	_reset_view_in_front_of_board(false)
	EventBus.ui_notification_requested.emit("Vista y giroscopio centrados frente al tablero.", false)
	EventBus.xai_rule_triggered.emit(0, "GYRO-3D", "Camara 3D y giroscopio recalibrados.")

func _on_god_tool_changed(new_tool: GameConstants.GodTool) -> void:
	_active_tool = new_tool

func _on_world_truth_changed(truth_snapshot: Dictionary) -> void:
	var new_size: Vector2i = truth_snapshot.get("grid_size", GameConstants.DEFAULT_GRID_SIZE) as Vector2i
	if new_size != _grid_size:
		_grid_size = new_size
		_cursor_cell = Vector2i(
			clampi(_cursor_cell.x, 0, _grid_size.x - 1),
			clampi(_cursor_cell.y, 0, _grid_size.y - 1)
		)
		_reset_view_in_front_of_board(false)

func _soft_knee_deadzone(value: float, deadzone: float) -> float:
	var mag: float = absf(value)
	if mag <= deadzone:
		return 0.0
	var excess: float = mag - deadzone
	var ramp: float = clampf(excess / maxf(deadzone * 1.4, 0.001), 0.0, 1.0)
	var smooth_weight: float = ramp * ramp * (3.0 - 2.0 * ramp)
	return signf(value) * excess * smooth_weight

func _y_sign() -> float:
	# 1.0 = Normal (arriba mira arriba, abajo mira abajo) | -1.0 = Invertido (opcional en Opciones)
	return -1.0 if PlatformManager.invert_gyro_y else 1.0

func _process(delta: float) -> void:
	if not is_active_rig or not GameConstants.is_gameplay_active:
		return

	# Repeticion suave al mantener pulsada la cruceta D-Pad (selector de baldosa)
	if _dpad_held_dir != Vector2i.ZERO and not GameConstants.is_drawer_open:
		_dpad_repeat_timer -= delta
		if _dpad_repeat_timer <= 0.0:
			_move_cursor_screen_relative(_dpad_held_dir)
			_dpad_repeat_timer = DPAD_REPEAT_RATE
	elif GameConstants.is_drawer_open:
		_dpad_held_dir = Vector2i.ZERO

	# Gatillo derecho R2: colocar pieza activa
	var r2_trigger: float = Input.get_joy_axis(0, JOY_AXIS_TRIGGER_RIGHT)
	if r2_trigger > 0.55 and not _r2_was_pressed:
		_r2_was_pressed = true
		if not GameConstants.is_drawer_open:
			EventBus.god_action_requested.emit(_cursor_cell, _active_tool)
	elif r2_trigger < 0.25:
		_r2_was_pressed = false

	# Gatillo izquierdo L2: borrado rapido
	var l2_trigger: float = Input.get_joy_axis(0, JOY_AXIS_TRIGGER_LEFT)
	if l2_trigger > 0.55 and not _l2_was_pressed:
		_l2_was_pressed = true
		if not GameConstants.is_drawer_open:
			EventBus.god_action_requested.emit(_cursor_cell, GameConstants.GodTool.CLEAR_CELL)
	elif l2_trigger < 0.25:
		_l2_was_pressed = false

	# --- 1. CAMINAR LIBREMENTE ALREDEDOR DEL TABLERO FIJO (STICK IZQUIERDO) ---
	if not GameConstants.is_drawer_open and yaw_gimbal != null:
		var lx: float = _soft_knee_deadzone(Input.get_joy_axis(0, JOY_AXIS_LEFT_X), STICK_DEADZONE)
		var ly: float = _soft_knee_deadzone(Input.get_joy_axis(0, JOY_AXIS_LEFT_Y), STICK_DEADZONE)
		if absf(lx) > 0.001 or absf(ly) > 0.001:
			var fwd_xz: Vector3 = -yaw_gimbal.global_transform.basis.z
			fwd_xz.y = 0.0
			if fwd_xz.length_squared() > 0.0001:
				fwd_xz = fwd_xz.normalized()
			var right_xz: Vector3 = yaw_gimbal.global_transform.basis.x
			right_xz.y = 0.0
			if right_xz.length_squared() > 0.0001:
				right_xz = right_xz.normalized()
			# Stick arriba (ly < 0) camina hacia adelante; stick derecha (lx > 0) camina a la derecha
			_target_pos += (right_xz * lx + fwd_xz * (-ly)) * WALK_MOVE_SPEED * delta
			_clamp_player_position()

	# --- 2. ORIENTACION LIBRE DE LOS OJOS EN 3D (GIROSCOPIO + GRAVEDAD + STICK DERECHO) ---
	# Convencion estandar Godot 4 (regla de mano derecha):
	#   yaw (+): mirar izquierda | yaw (-): mirar derecha
	#   pitch (+): mirar arriba  | pitch (-): mirar abajo
	var desired_ang_vel: Vector2 = Vector2.ZERO
	var y_dir: float = _y_sign()
	var gravity_pitch_active: bool = false

	if gyro_enabled:
		var raw_grav: Vector3 = _read_raw_gravity()
		var raw_imu: Vector3 = _read_raw_imu_gyro()

		# 2A. Telefono Android / iOS: fusion Gravedad + Giroscopio (ventana magica 1:1)
		# Nota de Godot 4 (InputEventRunnable.java): Godot niega TYPE_GRAVITY/ACCELEROMETER
		# (apuntan hacia ABAJO, -9.81 en +UP), mientras TYPE_GYROSCOPE NO se niega.
		# Por tanto el vector vertical real hacia el cielo es: up_dir = -raw_grav.normalized().
		if raw_grav.length() > 2.0:
			var up_instant: Vector3 = -raw_grav.normalized()
			if not _has_gravity_lock:
				_filtered_up_dir = up_instant
				_has_gravity_lock = true
			else:
				var g_alpha: float = clampf(1.0 - exp(-GRAVITY_LOWPASS_HZ * delta), 0.0, 1.0)
				_filtered_up_dir = _filtered_up_dir.lerp(up_instant, g_alpha).normalized()

			# Inclinacion fisica directa (sin deriva, igual en vertical u horizontal):
			#   apuntar telefono ARRIBA (up.z < 0) -> pitch positivo (miras arriba)
			#   telefono vertical (up.z == 0)      -> pitch 0° (miras al horizonte)
			#   apuntar telefono ABAJO (up.z > 0)  -> pitch negativo (miras abajo al tablero)
			var physical_pitch: float = -asin(clampf(_filtered_up_dir.z, -0.97, 0.97)) * y_dir + _gravity_pitch_offset
			_target_pitch = lerpf(_target_pitch, clampf(physical_pitch, MIN_PITCH_RAD, MAX_PITCH_RAD), clampf(1.0 - exp(-9.0 * delta), 0.0, 1.0))
			gravity_pitch_active = true

			# Giro horizontal 1:1 alrededor del eje vertical real (+UP) — NUNCA invertido:
			#   girar telefono a la DERECHA (world_yaw_rate < 0) -> yaw disminuye (miras derecha)
			#   girar telefono a la IZQUIERDA (world_yaw_rate > 0) -> yaw aumenta (miras izquierda)
			if raw_imu.length_squared() > 0.0000001:
				if (raw_imu - _gyro_bias).length() < IMU_BIAS_STATIONARY_LIMIT:
					_gyro_bias = _gyro_bias.lerp(raw_imu, clampf(delta * 2.5, 0.0, 1.0))
				var clean_imu: Vector3 = raw_imu - _gyro_bias
				var world_yaw_rate: float = _soft_knee_deadzone(clean_imu.dot(_filtered_up_dir), IMU_DEADZONE_RAD)
				desired_ang_vel.x += world_yaw_rate * GYRO_YAW_SENS

		# 2B. Fallback IMU Linux IIO (sin gravedad)
		elif raw_imu.length_squared() > 0.0000001:
			if (raw_imu - _gyro_bias).length() < IMU_BIAS_STATIONARY_LIMIT:
				_gyro_bias = _gyro_bias.lerp(raw_imu, clampf(delta * 2.5, 0.0, 1.0))
			var clean_imu: Vector3 = raw_imu - _gyro_bias
			var raw_yaw: float = clean_imu.z if absf(clean_imu.z) >= absf(clean_imu.y) else clean_imu.y
			var gy_yaw: float = _soft_knee_deadzone(raw_yaw, IMU_DEADZONE_RAD)
			var gy_pitch: float = _soft_knee_deadzone(clean_imu.x, IMU_DEADZONE_RAD)
			desired_ang_vel.x += gy_yaw * GYRO_YAW_SENS
			desired_ang_vel.y += gy_pitch * GYRO_PITCH_SENS * y_dir

	# 2C. Joystick Derecho + Steam Input "Giroscopio -> Como Joystick (Stick Derecho)":
	#     Derecha (rx > 0) -> yaw disminuye (mirar derecha)
	#     Arriba  (ry < 0) -> pitch aumenta (mirar arriba, NO invertido!)
	var rx: float = _soft_knee_deadzone(Input.get_joy_axis(0, JOY_AXIS_RIGHT_X), STICK_DEADZONE)
	var ry: float = _soft_knee_deadzone(Input.get_joy_axis(0, JOY_AXIS_RIGHT_Y), STICK_DEADZONE)
	if absf(rx) > 0.001:
		desired_ang_vel.x -= rx * STICK_YAW_SPEED
	if absf(ry) > 0.001:
		if gravity_pitch_active:
			_gravity_pitch_offset = clampf(_gravity_pitch_offset - ry * STICK_PITCH_SPEED * y_dir * delta, deg_to_rad(-45.0), deg_to_rad(45.0))
		else:
			desired_ang_vel.y -= ry * STICK_PITCH_SPEED * y_dir

	# Filtro paso-bajo exponencial anti-temblor
	var vel_alpha: float = clampf(1.0 - exp(-VELOCITY_LOWPASS_HZ * delta), 0.0, 1.0)
	_filtered_ang_vel = _filtered_ang_vel.lerp(desired_ang_vel, vel_alpha)
	if _filtered_ang_vel.length_squared() < 0.00001:
		_filtered_ang_vel = Vector2.ZERO

	_target_yaw = wrapf(_target_yaw + _filtered_ang_vel.x * delta, -PI, PI)
	if not gravity_pitch_active:
		_target_pitch = clampf(_target_pitch + _filtered_ang_vel.y * delta, MIN_PITCH_RAD, MAX_PITCH_RAD)

	# Interpolacion sedosa de posicion y mirada (horizonte siempre nivelado roll = 0)
	var cam_alpha: float = clampf(1.0 - exp(-CAMERA_SMOOTH_HZ * delta), 0.0, 1.0)
	_current_pos = _current_pos.lerp(_target_pos, cam_alpha)
	_current_yaw = lerp_angle(_current_yaw, _target_yaw, cam_alpha)
	_current_pitch = lerpf(_current_pitch, _target_pitch, cam_alpha)

	_apply_gimbal_transform()

func _clamp_player_position() -> void:
	var center: Vector3 = _board_center()
	var offset_xz: Vector2 = Vector2(_target_pos.x - center.x, _target_pos.z - center.z)
	if offset_xz.length() > 26.0:
		offset_xz = offset_xz.normalized() * 26.0
		_target_pos.x = center.x + offset_xz.x
		_target_pos.z = center.z + offset_xz.y
	_target_pos.y = clampf(_target_pos.y, MIN_EYE_HEIGHT, MAX_EYE_HEIGHT)

func _walk_orbit_position_around_board(angle_delta_rad: float) -> void:
	# Desplaza fisicamente la posicion del jugador alrededor del tablero fijo (sin rotar el tablero)
	var center: Vector3 = _board_center()
	var rel: Vector3 = _target_pos - Vector3(center.x, _target_pos.y, center.z)
	rel = rel.rotated(Vector3.UP, angle_delta_rad)
	_target_pos.x = center.x + rel.x
	_target_pos.z = center.z + rel.z
	_target_yaw = wrapf(_target_yaw + angle_delta_rad, -PI, PI)

func _move_cursor_screen_relative(screen_dir: Vector2i) -> void:
	if camera == null:
		_move_cursor_by(screen_dir)
		return
	var inv_board_basis: Basis = GameConstants.board_global_transform.affine_inverse().basis
	var cam_right_board: Vector3 = inv_board_basis * camera.global_transform.basis.x
	var cam_fwd_board: Vector3 = inv_board_basis * (-camera.global_transform.basis.z)

	var desired_2d: Vector2 = Vector2.ZERO
	if screen_dir.x != 0:
		desired_2d = Vector2(cam_right_board.x, cam_right_board.z) * float(screen_dir.x)
	elif screen_dir.y != 0:
		desired_2d = Vector2(cam_fwd_board.x, cam_fwd_board.z) * float(-screen_dir.y)

	if desired_2d.length_squared() < 0.0001:
		_move_cursor_by(screen_dir)
		return

	var cardinal_step: Vector2i = Vector2i.ZERO
	if absf(desired_2d.x) >= absf(desired_2d.y):
		cardinal_step = Vector2i(1 if desired_2d.x > 0.0 else -1, 0)
	else:
		cardinal_step = Vector2i(0, 1 if desired_2d.y > 0.0 else -1)
	_move_cursor_by(cardinal_step)

func _move_cursor_by(delta_cell: Vector2i) -> void:
	var target: Vector2i = Vector2i(
		clampi(_cursor_cell.x + delta_cell.x, 0, _grid_size.x - 1),
		clampi(_cursor_cell.y + delta_cell.y, 0, _grid_size.y - 1)
	)
	_set_discrete_cursor(target)

func _set_discrete_cursor(cell: Vector2i) -> void:
	var clamped: Vector2i = Vector2i(
		clampi(cell.x, 0, _grid_size.x - 1),
		clampi(cell.y, 0, _grid_size.y - 1)
	)
	if clamped != _cursor_cell:
		_cursor_cell = clamped
		EventBus.cursor_cell_hovered.emit(_cursor_cell, true)

func _cycle_tool(offset: int) -> void:
	var count: int = GameConstants.get_tool_count()
	var next_idx: int = posmod(int(_active_tool) + offset, count)
	EventBus.god_tool_changed.emit(next_idx as GameConstants.GodTool)

func _cycle_eye_height() -> void:
	_height_preset_idx = (_height_preset_idx + 1) % HEIGHT_PRESETS.size()
	_target_pos.y = HEIGHT_PRESETS[_height_preset_idx]
	var labels: Array[String] = ["Bajo", "Medio", "Alto"]
	EventBus.ui_notification_requested.emit("Altura: %s" % [labels[_height_preset_idx]], false)

func _input(event: InputEvent) -> void:
	# Interceptar D-Pad ANTES que el foco GUI de Godot cuando el menu esta cerrado
	if not is_active_rig or not GameConstants.is_gameplay_active or GameConstants.is_drawer_open:
		return

	if event is InputEventJoypadButton:
		var jb: InputEventJoypadButton = event as InputEventJoypadButton
		var dpad_dir: Vector2i = Vector2i.ZERO
		match jb.button_index:
			JOY_BUTTON_DPAD_UP:
				dpad_dir = Vector2i(0, -1)
			JOY_BUTTON_DPAD_DOWN:
				dpad_dir = Vector2i(0, 1)
			JOY_BUTTON_DPAD_LEFT:
				dpad_dir = Vector2i(-1, 0)
			JOY_BUTTON_DPAD_RIGHT:
				dpad_dir = Vector2i(1, 0)
		if dpad_dir != Vector2i.ZERO:
			if jb.pressed:
				_move_cursor_screen_relative(dpad_dir)
				_dpad_held_dir = dpad_dir
				_dpad_repeat_timer = DPAD_INITIAL_DELAY
			else:
				if _dpad_held_dir == dpad_dir:
					_dpad_held_dir = Vector2i.ZERO
			get_viewport().set_input_as_handled()
			return

	if event is InputEventKey:
		var ke: InputEventKey = event as InputEventKey
		var key_dir: Vector2i = Vector2i.ZERO
		match ke.keycode:
			KEY_UP:
				key_dir = Vector2i(0, -1)
			KEY_DOWN:
				key_dir = Vector2i(0, 1)
			KEY_LEFT:
				key_dir = Vector2i(-1, 0)
			KEY_RIGHT:
				key_dir = Vector2i(1, 0)
		if key_dir != Vector2i.ZERO:
			if ke.pressed and not ke.echo:
				_move_cursor_screen_relative(key_dir)
				_dpad_held_dir = key_dir
				_dpad_repeat_timer = DPAD_INITIAL_DELAY
			elif not ke.pressed and _dpad_held_dir == key_dir:
				_dpad_held_dir = Vector2i.ZERO
			get_viewport().set_input_as_handled()
			return

func _unhandled_input(event: InputEvent) -> void:
	if not is_active_rig or not GameConstants.is_gameplay_active:
		return

	# Pantalla Tactil (Telefono Android / Steam Deck):
	#   - Toque rapido: coloca en la baldosa tocada
	#   - Arrastre 1 dedo horizontal: camina alrededor del tablero fijo | vertical: sube/baja altura
	#   - Pellizco 2 dedos: acercarse / alejarse del tablero fijo
	if event is InputEventScreenTouch:
		var st: InputEventScreenTouch = event as InputEventScreenTouch
		if st.pressed:
			_active_touches[st.index] = st.position
			if _active_touches.size() == 1:
				_touch_start_pos = st.position
				_touch_moved_dist = 0.0
			elif _active_touches.size() == 2:
				var pts: Array = _active_touches.values()
				_prev_pinch_dist = (pts[0] as Vector2).distance_to(pts[1] as Vector2)
		else:
			var was_single_tap: bool = (_active_touches.size() == 1 and _touch_moved_dist < TOUCH_TAP_MAX_MOVE_PX)
			_active_touches.erase(st.index)
			_prev_pinch_dist = 0.0
			if was_single_tap and camera != null and not GameConstants.is_drawer_open:
				var ray_origin: Vector3 = camera.project_ray_origin(st.position)
				var ray_normal: Vector3 = camera.project_ray_normal(st.position)
				var cell: Vector2i = GameConstants.world_ray_to_grid(ray_origin, ray_normal, _grid_size)
				if cell != Vector2i(-1, -1):
					_set_discrete_cursor(cell)
					EventBus.god_action_requested.emit(cell, _active_tool)
					get_viewport().set_input_as_handled()
		return

	if event is InputEventScreenDrag:
		var sd: InputEventScreenDrag = event as InputEventScreenDrag
		_active_touches[sd.index] = sd.position
		if _active_touches.size() == 1 and not GameConstants.is_drawer_open:
			_touch_moved_dist = maxf(_touch_moved_dist, sd.position.distance_to(_touch_start_pos))
			if _touch_moved_dist >= TOUCH_TAP_MAX_MOVE_PX:
				_walk_orbit_position_around_board(-sd.relative.x * TOUCH_WALK_ORBIT_SENS)
				_target_pos.y = clampf(_target_pos.y + sd.relative.y * 0.025, MIN_EYE_HEIGHT, MAX_EYE_HEIGHT)
				get_viewport().set_input_as_handled()
		elif _active_touches.size() == 2:
			var pts2: Array = _active_touches.values()
			var cur_dist: float = (pts2[0] as Vector2).distance_to(pts2[1] as Vector2)
			if _prev_pinch_dist > 1.0:
				var pinch_delta: float = cur_dist - _prev_pinch_dist
				var to_board: Vector3 = (_board_center() - _target_pos)
				var dist_now: float = to_board.length()
				if dist_now > 0.1:
					var desired_dist: float = clampf(dist_now - pinch_delta * 0.03, 4.0, 24.0)
					_target_pos = _board_center() - to_board.normalized() * desired_dist
					_clamp_player_position()
			_prev_pinch_dist = cur_dist
			get_viewport().set_input_as_handled()
		return

	# Raton capturado (R3/G) o arrastre con boton central: mirada libre estandar (NO invertida)
	if event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event as InputEventMouseMotion
		var is_captured_gyro: bool = _mouse_gyro_captured and not GameConstants.is_drawer_open and gyro_enabled
		var is_middle_drag: bool = Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE)
		if is_captured_gyro or is_middle_drag:
			var dx: float = clampf(_soft_knee_deadzone(mm.relative.x, MOUSE_CAPTURE_DEADZONE_PX), -MAX_SINGLE_FRAME_MOUSE_PX, MAX_SINGLE_FRAME_MOUSE_PX)
			var dy: float = clampf(_soft_knee_deadzone(mm.relative.y, MOUSE_CAPTURE_DEADZONE_PX), -MAX_SINGLE_FRAME_MOUSE_PX, MAX_SINGLE_FRAME_MOUSE_PX)
			# Derecha (dx > 0) -> yaw disminuye (mirar derecha) | Arriba (dy < 0) -> pitch aumenta (mirar arriba)
			_target_yaw = wrapf(_target_yaw - dx * MOUSE_YAW_SENS, -PI, PI)
			_target_pitch = clampf(_target_pitch - dy * MOUSE_PITCH_SENS * _y_sign(), MIN_PITCH_RAD, MAX_PITCH_RAD)
			get_viewport().set_input_as_handled()
		return

	# Raton en modo visible (izq coloca, der borra, rueda acerca/aleja)
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.pressed and camera != null:
			if mb.button_index == MOUSE_BUTTON_WHEEL_UP or mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				var dir_sign: float = 1.0 if mb.button_index == MOUSE_BUTTON_WHEEL_UP else -1.0
				var fwd: Vector3 = -camera.global_transform.basis.z.normalized()
				_target_pos += fwd * dir_sign * 1.4
				_clamp_player_position()
				get_viewport().set_input_as_handled()
				return
			elif (mb.button_index == MOUSE_BUTTON_LEFT or mb.button_index == MOUSE_BUTTON_RIGHT) and not _mouse_gyro_captured and not GameConstants.is_drawer_open:
				var ray_origin: Vector3 = camera.project_ray_origin(mb.position)
				var ray_normal: Vector3 = camera.project_ray_normal(mb.position)
				var cell: Vector2i = GameConstants.world_ray_to_grid(ray_origin, ray_normal, _grid_size)
				if cell != Vector2i(-1, -1):
					_set_discrete_cursor(cell)
					var chosen_tool: GameConstants.GodTool = GameConstants.GodTool.CLEAR_CELL if mb.button_index == MOUSE_BUTTON_RIGHT else _active_tool
					EventBus.god_action_requested.emit(cell, chosen_tool)
					get_viewport().set_input_as_handled()
		return

	# Esquema unificado de 4 botones principales configurables
	if event.is_action_pressed("action_primary", false, true):
		EventBus.sim_control_requested.emit("TOGGLE_PAUSE")
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("action_back", false, true):
		EventBus.sim_control_requested.emit("RESET")
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("action_menu", false, true):
		EventBus.menu_drawer_toggled.emit()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("action_aux", false, true):
		_cycle_tool(1)
		get_viewport().set_input_as_handled()
		return

	# Botones extra de Steam Deck / Mando
	if event is InputEventJoypadButton:
		var jb: InputEventJoypadButton = event as InputEventJoypadButton
		if not jb.pressed:
			return
		match jb.button_index:
			JOY_BUTTON_BACK:
				recalibrate_gyro()
				get_viewport().set_input_as_handled()
			JOY_BUTTON_LEFT_STICK:
				_cycle_eye_height()
				get_viewport().set_input_as_handled()
			JOY_BUTTON_RIGHT_STICK:
				_set_mouse_gyro_capture(not _mouse_gyro_captured)
				EventBus.ui_notification_requested.emit(
					"Giroscopio Raton Capturado: %s" % ["ACTIVO" if _mouse_gyro_captured else "LIBRE"], false
				)
				get_viewport().set_input_as_handled()
		return

	# Teclado de pruebas en modo Deck (WASD camina alrededor del tablero fijo!)
	if event is InputEventKey:
		var ke: InputEventKey = event as InputEventKey
		if not ke.pressed or ke.echo:
			return
		match ke.keycode:
			KEY_W:
				var f: Vector3 = -yaw_gimbal.global_transform.basis.z
				f.y = 0.0
				_target_pos += f.normalized() * 1.5
				_clamp_player_position()
			KEY_S:
				var b: Vector3 = yaw_gimbal.global_transform.basis.z
				b.y = 0.0
				_target_pos += b.normalized() * 1.5
				_clamp_player_position()
			KEY_A:
				var l: Vector3 = -yaw_gimbal.global_transform.basis.x
				l.y = 0.0
				_target_pos += l.normalized() * 1.5
				_clamp_player_position()
			KEY_D:
				var r: Vector3 = yaw_gimbal.global_transform.basis.x
				r.y = 0.0
				_target_pos += r.normalized() * 1.5
				_clamp_player_position()
			KEY_ENTER, KEY_KP_ENTER:
				EventBus.god_action_requested.emit(_cursor_cell, _active_tool)
			KEY_C:
				recalibrate_gyro()
			KEY_G:
				_set_mouse_gyro_capture(not _mouse_gyro_captured)
				EventBus.ui_notification_requested.emit(
					"Giroscopio Raton Capturado: %s" % ["ACTIVO" if _mouse_gyro_captured else "LIBRE"], false
				)
			KEY_N:
				EventBus.sim_control_requested.emit("STEP")
