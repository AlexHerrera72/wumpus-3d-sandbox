class_name MainSandbox
extends Node3D
## Ensamblador Principal: MainSandbox
## Script raiz auto-contenido que construye la iluminacion 3D (WorldEnvironment y
## DirectionalLight3D) e instancia automaticamente SandboxBoard3D, RigSwitcher,
## HUD_Controller y SimulationManager sin acoplamiento directo entre ellos.

var simulation_manager: SimulationManager
var sandbox_board: SandboxBoard3D
var rig_switcher: RigSwitcher
var hud_controller: HUD_Controller

func _ready() -> void:
	_setup_lighting_and_environment()
	_instantiate_subsystems()

func _setup_lighting_and_environment() -> void:
	var world_env: WorldEnvironment = WorldEnvironment.new()
	world_env.name = "SandboxWorldEnvironment"

	var env: Environment = Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky: Sky = Sky.new()
	var sky_mat: ProceduralSkyMaterial = ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.035, 0.045, 0.068)
	sky_mat.sky_horizon_color = Color(0.115, 0.140, 0.190)
	sky_mat.ground_bottom_color = Color(0.028, 0.032, 0.044)
	sky_mat.ground_horizon_color = Color(0.085, 0.100, 0.135)
	sky_mat.sky_curve = 0.28
	sky_mat.ground_curve = 0.25
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.70, 0.76, 0.86)
	env.ambient_light_energy = 0.65
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	world_env.environment = env
	add_child(world_env)

	var sun_light: DirectionalLight3D = DirectionalLight3D.new()
	sun_light.name = "KeyDirectionalLight3D"
	sun_light.rotation_degrees = Vector3(-52.0, -35.0, 0.0)
	sun_light.light_color = Color(0.98, 0.96, 0.92)
	sun_light.light_energy = 1.25
	sun_light.shadow_enabled = true
	sun_light.directional_shadow_max_distance = 48.0
	sun_light.shadow_bias = 0.04
	add_child(sun_light)

	var fill_light: DirectionalLight3D = DirectionalLight3D.new()
	fill_light.name = "FillDirectionalLight3D"
	fill_light.rotation_degrees = Vector3(-32.0, 145.0, 0.0)
	fill_light.light_color = Color(0.55, 0.72, 0.95)
	fill_light.light_energy = 0.42
	fill_light.shadow_enabled = false
	add_child(fill_light)

	_setup_spatial_tabletop_studio()

func _setup_spatial_tabletop_studio() -> void:
	# Referencias arquitectonicas 3D fijas en la habitacion (grilla de suelo, anillo y
	# 4 columnas distantes) para que al mover la camara se perciba claramente que la
	# maqueta permanece fija en el espacio y eres tu quien camina a su alrededor.
	var studio_root: Node3D = Node3D.new()
	studio_root.name = "SpatialStudioReference3D"
	var cx: float = float(GameConstants.DEFAULT_GRID_SIZE.x - 1) * GameConstants.CELL_SIZE * 0.5
	var cz: float = float(GameConstants.DEFAULT_GRID_SIZE.y - 1) * GameConstants.CELL_SIZE * 0.5
	studio_root.position = Vector3(cx, -9.5, cz)
	add_child(studio_root)

	var floor_disc: MeshInstance3D = MeshInstance3D.new()
	floor_disc.name = "StudioFloorDisc"
	var disc_mesh: CylinderMesh = CylinderMesh.new()
	disc_mesh.top_radius = 28.0
	disc_mesh.bottom_radius = 28.0
	disc_mesh.height = 0.12
	disc_mesh.radial_segments = 48
	floor_disc.mesh = disc_mesh
	var disc_mat: StandardMaterial3D = StandardMaterial3D.new()
	disc_mat.albedo_color = Color(0.060, 0.068, 0.086, 1.0)
	disc_mat.roughness = 0.95
	disc_mat.metallic = 0.04
	floor_disc.material_override = disc_mat
	studio_root.add_child(floor_disc)

	# Grilla espacial fija sobre el suelo del estudio (referencia de paralaje 3D)
	var grid_imm: ImmediateMesh = ImmediateMesh.new()
	grid_imm.surface_begin(Mesh.PRIMITIVE_LINES)
	var half_span: float = 20.0
	var step: float = 4.0
	var pos_val: float = -half_span
	while pos_val <= half_span + 0.01:
		grid_imm.surface_add_vertex(Vector3(pos_val, 0.09, -half_span))
		grid_imm.surface_add_vertex(Vector3(pos_val, 0.09, half_span))
		grid_imm.surface_add_vertex(Vector3(-half_span, 0.09, pos_val))
		grid_imm.surface_add_vertex(Vector3(half_span, 0.09, pos_val))
		pos_val += step
	grid_imm.surface_end()
	var grid_inst: MeshInstance3D = MeshInstance3D.new()
	grid_inst.name = "StudioFloorGrid"
	grid_inst.mesh = grid_imm
	var grid_mat: StandardMaterial3D = StandardMaterial3D.new()
	grid_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	grid_mat.albedo_color = Color(0.28, 0.36, 0.48, 0.26)
	grid_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	grid_inst.material_override = grid_mat
	studio_root.add_child(grid_inst)

	var ring_mesh_inst: MeshInstance3D = MeshInstance3D.new()
	ring_mesh_inst.name = "StudioBoundaryRing"
	var torus: TorusMesh = TorusMesh.new()
	torus.inner_radius = 12.2
	torus.outer_radius = 12.42
	torus.rings = 16
	torus.ring_segments = 64
	ring_mesh_inst.mesh = torus
	ring_mesh_inst.position = Vector3(0.0, 0.10, 0.0)
	var ring_mat: StandardMaterial3D = StandardMaterial3D.new()
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	ring_mat.albedo_color = Color(0.32, 0.50, 0.72, 0.48)
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring_mesh_inst.material_override = ring_mat
	studio_root.add_child(ring_mesh_inst)

	# 4 columnas arquitectonicas sutiles y marcadores cardinales fijos en la habitacion
	var pillar_mesh: CylinderMesh = CylinderMesh.new()
	pillar_mesh.top_radius = 0.28
	pillar_mesh.bottom_radius = 0.34
	pillar_mesh.height = 18.0
	var pillar_mat: StandardMaterial3D = StandardMaterial3D.new()
	pillar_mat.albedo_color = Color(0.12, 0.14, 0.18, 1.0)
	pillar_mat.roughness = 0.85
	var pillar_offsets: Array[Vector3] = [
		Vector3(-18.0, 9.0, -18.0),
		Vector3(18.0, 9.0, -18.0),
		Vector3(-18.0, 9.0, 18.0),
		Vector3(18.0, 9.0, 18.0)
	]
	for idx: int in range(pillar_offsets.size()):
		var pil: MeshInstance3D = MeshInstance3D.new()
		pil.name = "StudioPillar_%d" % [idx]
		pil.mesh = pillar_mesh
		pil.position = pillar_offsets[idx]
		pil.material_override = pillar_mat
		studio_root.add_child(pil)

func _instantiate_subsystems() -> void:
	sandbox_board = SandboxBoard3D.new()
	sandbox_board.name = "SandboxBoard3D"
	add_child(sandbox_board)

	rig_switcher = RigSwitcher.new()
	rig_switcher.name = "RigSwitcher"
	add_child(rig_switcher)

	hud_controller = HUD_Controller.new()
	hud_controller.name = "HUD_Controller"
	add_child(hud_controller)

	simulation_manager = SimulationManager.new()
	simulation_manager.name = "SimulationManager"
	add_child(simulation_manager)
