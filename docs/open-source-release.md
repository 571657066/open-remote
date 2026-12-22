# 再分发检查 / Redistribution checklist

- 保留 [LICENSE](../LICENSE)、[NOTICE](../NOTICE) 和[第三方声明](../THIRD_PARTY.md)。按 CPAL 第 14 条和附录 B 核对署名。原版客户端在「关于」页展示署名，服务端网页单独展示。记录修改和日期，提供本次发布或部署所对应的源码和构建安装脚本。
- 核对实际随包交付的依赖、字体、驱动及其许可。分发 FFmpeg 时，请提供相应版本的源代码、补丁、构建说明和许可，并允许替换动态库。参见 [FFmpeg 源码脚本](../scripts/ffmpeg-source.py)。
- 请在分发或集成可选音频驱动前核实厂商授权。详见[第三方声明](../THIRD_PARTY.md)。

Keep the license and notices, check attribution under CPAL section 14 and Exhibit B, document changes and dates, and provide matching sources and build and installation scripts. The original client displays attribution in About. Server web pages display it separately. Review the components actually shipped, including fonts and drivers. When shipping FFmpeg, include the corresponding source, patches, build instructions and licenses, and allow library replacement. Check vendor terms before integrating or distributing optional audio drivers.
