# 再分发检查 / Redistribution checklist

- 保留 [LICENSE](../LICENSE)、[NOTICE](../NOTICE) 和[第三方声明](../THIRD_PARTY.md)。按 GPLv3 第 7(b) 条在相关材料或适当法律声明中保留指定作者署名。无需固定横幅或启动画面。
- 分发修改版时按第 5 条标明修改及日期，按 GPLv3 许可整个受覆盖作品，并核对交互界面的法律声明。
- 分发二进制文件时按第 6 条提供完整对应源码，包括所需的构建和安装脚本。采用第 6(d) 条的下载方式时，在二进制文件旁注明如何免费获取对应版本源码，核对是否需要提供安装信息。修改版不能仅指向上游仓库。
- 仅网络交互且未传送程序副本，不会仅因此产生提供源码的义务。单独检查实际发送给浏览器的客户端代码。
- 核对实际随包交付的依赖、字体、驱动及其许可。分发 FFmpeg 时，请提供相应版本的源代码、补丁、构建说明和许可，并允许替换动态库。参见 [FFmpeg 源码脚本](../scripts/ffmpeg-source.py)。
- 请在分发或集成可选音频驱动前核实厂商授权。详见[第三方声明](../THIRD_PARTY.md)。

- Retain the license, copyright and third-party notices. Preserve the attribution in NOTICE under GPLv3 section 7(b) in the relevant material or appropriate legal notices. No persistent banner or splash screen is required.
- When distributing modifications, mark changes and dates, license the entire covered work under GPLv3 and check interactive legal notices under section 5.
- Provide complete Corresponding Source for binaries under section 6, including required build and installation scripts. For section 6(d) downloads, place clear directions for obtaining the matching source at no additional charge next to the binaries. Check whether Installation Information is required. An upstream link alone cannot cover downstream changes.
- Network interaction alone without transferring a copy does not trigger a source offer. Check any code sent to browsers separately.
- Review the components actually shipped, including fonts and drivers. When shipping FFmpeg, include the corresponding source, patches, build instructions and licenses, and allow library replacement. Check vendor terms before integrating or distributing optional audio drivers.
