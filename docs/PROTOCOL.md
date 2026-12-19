# 通信协议 v1

手机是客户端，电脑是服务端。TCP，Bonjour 服务类型 `_iostouchpad._tcp`。整数与浮点一律大端序。

## 分帧
`UInt16 长度 | 内容`，内容 1–1024 字节。

## 握手（明文）
1. 电脑 → 手机：`"TPAD" | UInt8 版本=1 | salt[16] | serverNonce[16]`。salt 每台电脑固定，也用作电脑的标识。
2. 手机 → 电脑：`"TPAD" | UInt8 版本=1 | clientNonce[16]`
3. 双方计算：
   - `master = PBKDF2-HMAC-SHA256(配对码 ASCII 大写, salt, 200000 次, 32 字节)`
   - `c2s / s2c = HKDF-SHA256(ikm=master, salt=serverNonce‖clientNonce, info="c2s"/"s2c", 32 字节)`
4. 此后每帧为 `AES-256-GCM 密文 ‖ tag[16]`，nonce 为 `4 字节 0 ‖ UInt64 计数器`，两个方向各自从 0 递增，无 AAD。
5. 手机先发 `hello`，电脑解密成功后回 `ready`。解密失败时电脑发单字节明文帧 `FF`（配对码错误）并断开。

配对码为 8 位，字符集 `ABCDEFGHJKLMNPQRSTUVWXYZ23456789`（40 bit）。

## 消息（解密后）
| 类型 | 方向 | 内容 |
|---|---|---|
| `01` hello | 手机→电脑 | UTF-8 手机名 |
| `02` move | 手机→电脑 | Float32 dx, dy（已加速，单位为屏幕点） |
| `03` button | 手机→电脑 | UInt8 键（0 左 1 右）, UInt8 按下(1)/松开(0) |
| `04` scroll | 手机→电脑 | UInt8 阶段, Float32 dx, dy（像素；dy 为正表示内容向下移） |
| `06` swipe | 手机→电脑 | UInt8 方向（0 横 1 纵 2 多指捏合）, UInt8 手势阶段, Float32 累计进度, Float32 速度（进度/秒）；向右、向上、张开为正；began 的进度不为 0，符号表示方向 |
| `07` zoom | 手机→电脑 | UInt8 手势阶段, Float32 缩放增量 |
| `08` rotate | 手机→电脑 | UInt8 手势阶段, Float32 角度增量（逆时针为正） |
| `09` action | 手机→电脑 | UInt8：0 智能缩放，1 查词，2 通知中心 |
| `05` ping | 手机→电脑 | 无，每 2 秒一次 |
| `81` ready | 电脑→手机 | UTF-8 电脑名 |
| `82` pong | 电脑→手机 | 无 |
| `83` config | 电脑→手机 | UTF-8 JSON，字段见 `Shared/TrackpadConfig.swift`；连接后及设置变化时发送 |

滚动阶段：0 began，1 changed，2 ended，3 momentumBegan，4 momentumChanged，5 momentumEnded。

手势阶段：0 began，1 changed，2 ended，3 cancelled。

未知类型应忽略。6 秒没有收到数据即视为断开；电脑端断开时必须松开所有按住的键。双击次数由电脑端计算：同一位置两次按下的间隔默认不超过 0.25 秒才算双击（触屏轻点比鼠标快，不宜沿用系统阈值）。
