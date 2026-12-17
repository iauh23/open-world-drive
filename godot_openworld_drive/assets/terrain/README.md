# Terrain and road texture sources

Ground and road texture maps are from Poly Haven and are released under CC0:

- `grass_*`: [Sparse Grass](https://polyhaven.com/a/sparse_grass) (2K)
- `dirt_*`: [Dirt](https://polyhaven.com/a/dirt) (2K)
- `rock_*`: [Rock Ground](https://polyhaven.com/a/rock_ground) (2K)
- `asphalt_*`: [Asphalt Track](https://polyhaven.com/a/asphalt_track) (1K)

`albedo` is the diffuse map, `normal` is the OpenGL normal map
(`nor_gl` on Poly Haven), and `roughness` is the grayscale roughness map.
The shaders tile these in world space and blend terrain layers from the
vertex biome ID and surface slope, with macro-variation noise, triplanar
side projection on steep faces, and a rotated detail-normal layer.