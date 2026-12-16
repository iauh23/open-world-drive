# Terrain and road texture sources

These 1K texture maps are from Poly Haven and are released under CC0:

- `grass_*`: [Sparse Grass](https://polyhaven.com/a/sparse_grass)
- `dirt_*`: [Dirt](https://polyhaven.com/a/dirt)
- `rock_*`: [Rock Ground](https://polyhaven.com/a/rock_ground)
- `asphalt_*`: [Asphalt Track](https://polyhaven.com/a/asphalt_track)

`albedo` is the diffuse map, `normal` is the OpenGL normal map, and
`roughness` is the grayscale roughness map. The shaders tile these in world
space and blend terrain layers from the vertex biome ID and surface slope.
