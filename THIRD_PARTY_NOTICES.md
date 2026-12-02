# Third-Party Notices

本仓库及构建产物包含或参考以下第三方开源项目的代码与声明。原始许可证、版权行与免责条款均完整保留。

## 1. Stats (`exelban/stats`)

- **来源**：<https://github.com/exelban/stats>
- **版本 / 提交**：v3.1.2（`fa4235cd83f19f05d9369dd10c3d2ca8ab880fc6`）
- **许可证**：MIT License
- **版权**：`Copyright (c) 2019 Serhiy Mytrovtsiy`（`upstream/LICENSE`）；源文件头 `Copyright © 2021 Serhiy Mytrovtsiy. All rights reserved.`（`upstream/smc.swift`）
- **本仓库文件范围**：
  - `upstream/smc.swift`（原样保留，源自上游 `SMC/smc.swift`）
  - `upstream/LICENSE`（原样保留，构建时同步复制到 `系统仪表.app/Contents/Resources/Stats-LICENSE.txt`）
  - `upstream/SHA256SUMS`（用于构建前校验上游文件完整性）
  - `patches/read-only-smc.patch`（构建时应用到 `smc.swift` 的副本：移除硬件写入与风扇控制接口，保留零转速与未对齐安全解码）
  - `Sources/Sampler.swift` 中的部分 Apple Silicon SMC 温度传感器键名参考自同一提交的上游 `Modules/Sensors/values.swift`

### 原始许可证原文（`upstream/LICENSE`）

```text
MIT License

Copyright (c) 2019 Serhiy Mytrovtsiy

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## 2. 参考资料（未包含源码）

- **iSMC**（<https://github.com/dkorunic/iSMC>，`smc/sensors.go`）：仅用于核对 Apple Silicon 左右 Thunderbolt 端口温度传感器 SMC 键名（`TaLT`、`TaRT`），本仓库未包含其代码。
- **NOAA Solar Calculation Details**（<https://gml.noaa.gov/grad/solcalc/solareqns.PDF>）：`Sources/Solar.swift` 据此在本地离线计算日出与日落时间。
