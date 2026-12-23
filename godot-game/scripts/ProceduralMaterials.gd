extends RefCounted

## Generates procedural noise-textured StandardMaterial3D instances for buildings, terrain, and props.


static func make_textured_material(
	base_color: Color,
	roughness: float = 0.85,
	metallic: float = 0.0,
	noise_freq: float = 0.06,
	bump_scale: float = 1.5,
	uv_scale: Vector3 = Vector3(1, 1, 1),
	emission_color: Color = Color.BLACK,
	emission_energy: float = 0.0
) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = base_color
	mat.roughness = roughness
	mat.metallic = metallic
	mat.uv1_scale = uv_scale
	mat.uv1_triplanar = true

	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise.frequency = noise_freq
	noise.fractal_octaves = 3

	var albedo_tex := NoiseTexture2D.new()
	albedo_tex.width = 128
	albedo_tex.height = 128
	albedo_tex.seamless = true
	albedo_tex.noise = noise

	var grad := Gradient.new()
	grad.set_color(0, base_color.darkened(0.12))
	grad.set_color(1, base_color.lightened(0.08))
	albedo_tex.color_ramp = grad
	mat.albedo_texture = albedo_tex

	if bump_scale > 0.0:
		var normal_tex := NoiseTexture2D.new()
		normal_tex.width = 128
		normal_tex.height = 128
		normal_tex.seamless = true
		normal_tex.as_normal_map = true
		normal_tex.bump_strength = bump_scale
		normal_tex.noise = noise
		mat.normal_enabled = true
		mat.normal_texture = normal_tex

	if emission_energy > 0.0:
		mat.emission_enabled = true
		mat.emission = emission_color
		mat.emission_energy_multiplier = emission_energy

	return mat


static func make_flat_material(
	color: Color,
	roughness: float = 0.7,
	metallic: float = 0.0,
	emission_energy: float = 0.0
) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = metallic
	if emission_energy > 0.0:
		mat.emission_enabled = true
		mat.emission = color
		mat.emission_energy_multiplier = emission_energy
	return mat
