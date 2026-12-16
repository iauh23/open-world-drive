class_name TerrainPalette
extends RefCounted
## Ground colouring and biome classification, shared by the streamed terrain and
## the static background terrain.
##
## Both renderers must agree on what the ground looks like at a given point, or
## the seam where the streamed ring meets the far mesh would change colour. That
## is why this lives in one place instead of inside either mesh builder.

const DESERT := "desert"
const STEPPE := "steppe"
const FOREST := "forest"
const ALPINE := "alpine"
const COASTAL := "coastal"

## Snow line in metres for a 0..1 temperature. Cold maps hold snow far lower.
static func snow_line(temperature: float) -> float:
	return lerpf(210.0, 430.0, clampf(temperature, 0.0, 1.0))

## Which biome a point belongs to. Order matters: altitude and slope win over
## dryness, so a snowy peak never reports as desert.
static func biome(climate: Vector2, h: float, normal: Vector3) -> String:
	var temperature := climate.x
	var moisture := climate.y
	var slope := 1.0 - clampf(normal.y, 0.0, 1.0)

	if h > snow_line(temperature) - 20.0 or h > 170.0:
		return ALPINE
	if h < 10.0 and moisture >= 0.42:
		return COASTAL
	# Keep the default island predominantly green; reserve true desert ground for
	# distinctly hot, dry regions instead of letting average climate turn most
	# slopes brown.
	if temperature > 0.72 and moisture < 0.34:
		return DESERT
	if moisture < 0.43:
		return STEPPE
	return FOREST

static func classify(sampler: TerrainSampler, x: float, z: float) -> String:
	var h := sampler.height(x, z)
	return biome(sampler.climate(x, z), h, sampler.slope_normal(x, z))

static func display_name(kind: String) -> String:
	match kind:
		DESERT:
			return "desert"
		STEPPE:
			return "steppe"
		ALPINE:
			return "alpine"
		COASTAL:
			return "coast"
	return "forest"

## Albedo for one ground vertex. `wx`/`wz` only feed the low frequency variation
## that keeps large flat areas from reading as a solid fill.
static func ground_color(climate: Vector2, h: float, normal: Vector3, wx: float, wz: float) -> Color:
	# Nudge the climate lookup with a coarse wobble so biome borders break up
	# into bays and spurs instead of reading as a contour line drawn on the map.
	var jitter := sin(wx * 0.026 + 1.3) * sin(wz * 0.031 - 0.7) * 0.055
	climate = Vector2(climate.x + jitter, climate.y - jitter * 0.8)

	var kind := biome(climate, h, normal)
	var slope := 1.0 - clampf(normal.y, 0.0, 1.0)

	var patch := 0.5 + 0.5 * sin(wx * 0.021) * sin(wz * 0.017)
	var patch2 := 0.5 + 0.5 * sin(wx * 0.068 + 1.7) * sin(wz * 0.059 - 0.9)
	var blend := clampf(patch * 0.65 + patch2 * 0.35, 0.0, 1.0)

	var color := Color(0.20, 0.31, 0.14)
	var biome_id := 0.50
	match kind:
		DESERT:
			biome_id = 0.10
			color = Color(0.44, 0.36, 0.24).lerp(Color(0.52, 0.43, 0.28), blend)
		STEPPE:
			biome_id = 0.30
			# Steppe is dry grassland, not bare ochre dirt. Keep a visible green
			# component so broad slopes don't read as a giant brown construction cut.
			color = Color(0.31, 0.40, 0.20).lerp(Color(0.25, 0.34, 0.16), blend)
		ALPINE:
			biome_id = 0.70
			color = Color(0.31, 0.30, 0.29).lerp(Color(0.39, 0.38, 0.37), blend)
		COASTAL:
			biome_id = 0.90
			color = Color(0.43, 0.40, 0.30).lerp(Color(0.37, 0.35, 0.27), blend)
		FOREST:
			biome_id = 0.50
			color = Color(0.20, 0.31, 0.14).lerp(Color(0.14, 0.24, 0.11), blend)
		_:
			color = Color(0.23, 0.33, 0.16).lerp(Color(0.15, 0.24, 0.12), blend)

	# Bare rock shows through on steep faces whatever the biome.
	# Expose stone only on genuinely cliff-like faces. The old threshold made
	# ordinary hillsides look like bare, hard-edged cuts.
	color = color.lerp(Color(0.36, 0.35, 0.34), smoothstep(0.68, 0.93, slope) * 0.58)
	# Beaches and river silt near sea level.
	color = color.lerp(Color(0.41, 0.37, 0.28), 1.0 - smoothstep(1.0, 6.5, h))

	var line := snow_line(climate.x)
	var snow := smoothstep(line - 15.0, line + 40.0, h) * (1.0 - smoothstep(0.55, 0.82, slope))
	color = color.lerp(Color(0.88, 0.90, 0.94), clampf(snow, 0.0, 1.0))

	var variation := 0.93 + 0.14 * patch2
	return Color(color.r * variation, color.g * variation, color.b * variation, biome_id)
