# RealCalc 发行材料与署名核对

本文件供发布前逐项核对。它没有替换上游的许可证和权利说明，也未为第三方材料追加授权。

| 对象 | 当前证据 | 分发前需要确认 |
| --- | --- | --- |
| 项目源码 | [RealCalc 的 LICENSE](https://github.com/RanchoNICEGUY/RealCalc/blob/10619a341c4cc9159e5b7887e87833500ded75fd/LICENSE) 为 GNU GPL 第 3 版正文。 | 保留既有许可证和作者声明，核对发布版本、对应源码及构建说明。 |
| 模拟核心 | [项目声明](https://github.com/RanchoNICEGUY/RealCalc/blob/10619a341c4cc9159e5b7887e87833500ded75fd/README.zh-CN.md#L124-L128) 指向 [Wabbitemu-Android](https://github.com/Sternbach-Software/Wabbitemu-Android) 与 [Firebird](https://github.com/nspire-emus/firebird)。 | 核实实际链接的提交和补丁，逐个保留相应版本的许可证、声明与必需的源代码材料。链接只用于指明来源。 |
| 界面与声音 | 发行脚本将面板、图标和按键音复制进应用。 | 逐个核对设计、图片、声音、字体与商标的来源。确认可分发前不打包不明材料。 |
| 设备资料与用户状态 | [使用说明](https://github.com/RanchoNICEGUY/RealCalc/blob/10619a341c4cc9159e5b7887e87833500ded75fd/README.zh-CN.md#L54-L74) 要求用户自备合法取得的设备文件。 | 隔离本机 ROM、固件、快照和用户数据。避免在发行包、演示录屏、测试样本与工单中附带它们。 |
| 本次增量 | 两个 Python 标准库脚本和两份中文说明，测试仅用合成样例。 | 确认维护者接受新增内容再合入。没有额外附带模拟器源码、二进制、图标或媒体文件。 |

完成逐项核对后，按 [发行复核步骤](RELEASE_REVIEW.zh-CN.md) 检查受控目录。真实发行包和授权状态需要另行核实。
