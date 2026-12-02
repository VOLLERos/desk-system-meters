# 采用的上游源码

本目录固定保存 [exelban/stats v3.1.2](https://github.com/exelban/stats/tree/fa4235cd83f19f05d9369dd10c3d2ca8ab880fc6)（提交 `fa4235cd83f19f05d9369dd10c3d2ca8ab880fc6`）的原样 [SMC/smc.swift](https://github.com/exelban/stats/blob/fa4235cd83f19f05d9369dd10c3d2ca8ab880fc6/SMC/smc.swift)（保留文件头 `Copyright © 2021 Serhiy Mytrovtsiy`）和 [MIT 许可证](LICENSE)（`Copyright (c) 2019 Serhiy Mytrovtsiy`）。部分 Apple Silicon 温度键名参考自同一提交的 [Modules/Sensors/values.swift](https://github.com/exelban/stats/blob/fa4235cd83f19f05d9369dd10c3d2ca8ab880fc6/Modules/Sensors/values.swift)。

构建时，[`build.sh`](../build.sh) 先用 `shasum -a 256 -c upstream/SHA256SUMS` 校验快照，再将 `smc.swift` 复制到临时目录并应用 [只读补丁](../patches/read-only-smc.patch)。该补丁移除了风扇控制和硬件写入方法，保留系统明确返回的零转速，并以未对齐安全方式解码浮点数，使读取失败和风扇停转分别呈现为缺测（`—`）与 `0 RPM`。

本仓库仅使用只读 SMC 读取器，不分发完整的 Stats 应用。
