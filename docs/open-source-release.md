# 再分发检查 / Redistribution checklist

- 保留 [LICENSE](../LICENSE)、[NOTICE](../NOTICE) 和[第三方声明](../THIRD_PARTY.md)。核对启动及会话署名，记录修改和日期，提供本次发布或部署所对应的源码和构建安装脚本。
- 核对实际随包交付的依赖、字体、驱动及其许可。分发 FFmpeg 时，请提供相应版本的源代码、补丁、构建说明和许可，并允许替换动态库。参见 [FFmpeg 源码脚本](../scripts/ffmpeg-source.py)。
- 请在分发或集成可选音频驱动前核实厂商授权。详见[第三方声明](../THIRD_PARTY.md)。

Keep the license and notices, check the attribution shown at launch and session start, document changes and dates, and provide matching sources and build and installation scripts. Review the components actually shipped, including fonts and drivers. When shipping FFmpeg, include the corresponding source, patches, build instructions and licenses, and allow library replacement. Check vendor terms before integrating or distributing optional audio drivers.
