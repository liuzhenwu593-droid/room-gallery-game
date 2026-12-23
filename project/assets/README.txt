全部资产均为自制程序化生成，无任何外部素材：

- textures/painting_00.png … painting_11.png：12 幅默认风景画，PIL 程序化绘画
  （日落雪山/帆船/森林/花田/瀑布/沙漠/雪夜/湖畔小屋/秋日林道/薰衣草/城市黄昏/星空）。
- textures/wood_floor.png、wood_floor_light.png、wood_dark.png、rug.png、
  rug_modern.png、rug_pink.png、wall_plaster.png、fabric.png、curtain.png、
  plaid.png、sky_day.png、sky_night.png、tv_poster.png、glass_rain.png、
  glass_frost.png：PIL 生成的材质/背景/玻璃效果贴图。
  生成脚本：tests/gen_assets.py
- video/default_tv.ogv：10 秒日落海边循环，854×480，Theora 视频 + Vorbis
  轻柔合成音垫（PIL 逐帧绘制 + ffmpeg 编码）。
- audio/rain.ogg、audio/snow_wind.ogg：14 秒无缝循环环境声，numpy 滤波噪声
  合成 + ffmpeg 编码 Vorbis。天气声音由主逻辑播放。
  生成脚本：tests/gen_media.py
