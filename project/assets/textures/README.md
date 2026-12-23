# 纹理来源与许可证

## pbr/ — Poly Haven CC0 1.0（2026-12-24 下载 1K JPG，经压缩/去色处理）

Poly Haven 全部资产为 CC0 1.0 Universal，可商用、再分发、无需署名（此处仍记录出处）。
来源页：https://polyhaven.com/a/<asset_id> ；下载经官方 API https://api.polyhaven.com

| 本地前缀 | Poly Haven 资产 | 作者 | 用途 | 处理 |
|---|---|---|---|---|
| floor_* | laminate_floor_02 | Charlotte Baglioni（摄影）/ Dario Barresi（处理） | 木地板 | diffuse 轻降饱和，1024；normal 1024；rough 512 |
| wall_* | white_plaster_02 | Rob Tuytel | 墙面/天花/花盆 | diffuse 提亮去色（只留微 mottling，主题色染色）；normal/rough 512 |
| fabric_* | cotton_jersey | colormass（摄影）/ Rico Cilliers（处理） | 沙发/抱枕布纹 | diffuse 去色提亮后主题染色；512 |
| linen_* | rough_linen | colormass（摄影）/ Rico Cilliers（处理） | 窗帘/纱帘/灯罩 | diffuse 去色提亮后主题染色；512 |
| wood_* | wood_table_001 | Dimitrios Savva（摄影）/ Rico Cilliers（处理） | 家具木/电视墙板/画框 | diffuse 提亮轻降饱和，1024；normal/rough 512 |
| carpet_* | dirty_carpet | Rohit Seervi | 地毯基底 | diffuse 去色提亮后主题染色，图案为几何边框；512 |

每套含 `_diff`（albedo）、`_nor`（OpenGL 法线）、`_rough`（粗糙度）三张。
导入设置：VRAM 压缩（ETC2/ASTC，项目 `import_etc2_astc=true`）+ mipmap + 各向异性过滤（材质内开启）。

## 自制

- `ao_blob.png` / `ao_strip.png`：程序生成的接触阴影/墙角 AO 渐变 alpha 贴图（补 Mobile 无 SSAO）。
- 其余 png（painting_*、sky_*、plaid、glass_*、tv_poster 等）：原有 PIL 程序化生成，见 ../README.txt。
  其中 wood_floor*.png / wood_dark.png / wall_plaster.png / fabric.png / curtain.png /
  rug*.png 已被 pbr/ 套装替代，房间代码不再引用（保留文件未删）。
