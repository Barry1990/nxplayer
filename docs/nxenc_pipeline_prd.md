# NXENC 单文件视频加密与 STRM 一条龙工具 PRD

> 文档版本：v1.0  
> 创建日期：2026-12-30  
> 适用范围：独立加密打包程序（与 **nxplayer** 播放端严格对齐协议，可直接交由 AI 按规格实现）

---

## 1. 背景与目标

### 1.1 背景
当前采用「HLS 切片 + AES-128」方案在百度网盘上存在以下痛点：
- 单个视频切片过多（小分片时长下可达上千个 `.ts`），上传排队慢、扫描压力大、易触发频控；
- 存在 `master.m3u8` / `index.m3u8` / `media_<hex>` / `.strm` 多层映射，目录管理复杂；
- 希望在**不重编码、不切片、网盘仅见 1 个随机密文文件**的前提下，实现 **nxplayer 直连秒开、字节级精确 Seek、零落盘实时解密播放**，同时保留清晰的 `.strm` 番号/片名索引供独立刮削渠道使用。

### 1.2 核心目标
构建一个独立、简洁、可幂等重复运行的工具，一条龙完成：
1. 扫描指定源目录中的视频文件；
2. 对 MP4 文件自动检测并在需要时无损执行 `faststart`（将 `moov` 索引移至文件头，提升秒开与 Seek 体验）；
3. 采用 **NXENC1（单文件 AES-CTR）** 流式加密为随机中性文件名（如 `a8f3c9d2e1b4.bin`）；
4. 自动生成对应 `<原片名>.strm` 索引文件（内容指向加密文件名及原扩展名）；
5. 维护本地映射台账 `manifest.jsonl`（支持断点/增量跳过，绝不上传至网盘）；
6. 提供 `verify`（随机偏移 Seek 解密比对）与 `decrypt`（完整还原原视频）能力，防止数据锁死。

### 1.3 非目标（本期不做）
- 不做视频重编码/转码/压制；
- 不自动删除或修改源视频文件；
- 不将密钥写入网盘、`.strm`、`manifest.jsonl` 或任何日志；
- 不内置 Emby / AList 服务端解密网关（Emby 原生不识别自定义 `.bin` 密文）。

---

## 2. 核心加密协议规范（`NXENC1`，字节级精确契约）

> **重要**：打包工具与 nxplayer 播放端 `LocalCryptProxy` 必须严格遵循以下字节布局与 Counter 计算规则，否则跨语言解密或 Seek 会错位。

### 2.1 文件布局

```text
+-----------------------+---------------------------+------------------------------+
| Offset 0..7 (8 bytes) | Offset 8..23 (16 bytes)   | Offset 24..EOF (N bytes)     |
+-----------------------+---------------------------+------------------------------+
| Magic: "NXENC1\0\0"   | base_nonce (16B random)   | AES-CTR ciphertext           |
+-----------------------+---------------------------+------------------------------+
```

- **Magic（8 字节）**：ASCII `"NXENC1"` 后跟两个 `0x00`，十六进制固定为：
  ```text
  4E 58 45 4E 43 31 00 00
  ```
- **base_nonce（16 字节）**：每个文件独立生成的密码学安全随机字节（`CSPRNG`），同一原片加密两次密文与 MD5 必须完全不同。
- **ciphertext（N 字节）**：与原视频文件字节数完全相等。
- **总大小关系**：
  ```text
  cipher_size = 24 + plain_size
  cipher_offset(plain_offset) = 24 + plain_offset
  ```

### 2.2 加密算法与密钥

- 根据输入密钥文件长度自动选择（无需额外标识位）：
  - **16 字节密钥** → **AES-128-CTR**（可直接复用既有 `master.key`）
  - **32 字节密钥** → **AES-256-CTR**（新建密钥时推荐）
- 其它密钥长度一律报错退出，拒绝执行。

### 2.3 随机寻址 Counter 计算规则（Seek 精确对齐核心）

采用 **128-bit 大端无符号整数 Counter**：

对于任意明文起始字节偏移量 `plain_offset`（`>= 0`）：
- `block_index = plain_offset // 16`（整数整除）
- `block_offset = plain_offset % 16`（块内起始字节，0..15）
- 第 `k` 个密码块（`k = block_index, block_index + 1, ...`）的 Counter 字节为：
  ```text
  counter_int = (uint128_be(base_nonce) + k) mod 2^128
  counter_block = to_bytes_16_big_endian(counter_int)
  keystream_block = AES_ECB_Encrypt(key, counter_block)
  ```
- 将密文（位于 `cipher_offset = 24 + plain_offset` 起）从 `keystream_block[block_offset:]` 开始逐字节异或，即可得到明文。
- 加解密完全对称（同一算法）。

> **实现提示**：
> - Python `cryptography` 库：`Cipher(algorithms.AES(key), modes.CTR(counter_block))` 默认即按 128-bit 大端递增；从 `plain_offset` 开始时先构造 `counter_block(base_nonce + block_index)`，并在首块丢弃 `block_offset` 字节 keystream（或先喂入 `block_offset` 个 `0x00` 对齐）。
> - **严禁使用 64-bit nonce + 64-bit counter 回绕的私有变体**，统一使用标准 128-bit 大端加法 `(base_nonce + block_index) mod 2^128`。

---

## 3. 输出目录与 `.strm` 规范

### 3.1 目录结构

```text
<output_dir>/
├── encrypted/                # 仅此目录上传百度网盘（如放到 /qnap/data/encrypted/）
│   ├── a8f3c9d2e1b4.bin
│   └── 7c1209fa88de.bin
├── strm/                     # 上传至 nxplayer 绑定的 STRM 媒体库目录
│   ├── DIGI-170.strm
│   └── ADN-796.strm
└── manifest.jsonl            # 仅本地保存（用于增量去重/排障/还原，禁止上传网盘！）
```

- **命名规则**：
  - 密文文件名：默认为 **12 位小写随机十六进制 + `.bin`**（可配置扩展名如 `.dat`），与本地已存在 `manifest.jsonl` 去重避免碰撞；
  - `.strm` 文件名：与源视频**去扩展名后完全一致**（如 `DIGI-170.mp4` → `DIGI-170.strm`），直接对接 nxplayer 及独立刮削渠道。

### 3.2 `.strm` 文件内容格式

UTF-8 无 BOM，单行文本：

```text
nxenc://a8f3c9d2e1b4.bin?ext=mp4&size=5368709120
```

参数说明：
- Scheme：`nxenc://`（用于 nxplayer 区分于旧的 `http://.../media_xxx/master.m3u8` HLS 条目）
- Host/Path：密文文件名（不含路径，支持用户在网盘任意移动 `encrypted/` 位置）
- `ext`（必填）：原视频容器扩展名（小写无点号，如 `mp4`、`mkv`、`avi`）
- `size`（可选）：原视频明文字节数（供校验与 UI 展示）

### 3.3 `manifest.jsonl` 单行 JSON Schema

每成功处理 1 个视频追加 1 行：

```json
{
  "version": 1,
  "sourcePath": "/Volumes/media/DIGI-170.mp4",
  "sourceName": "DIGI-170.mp4",
  "sourceTitle": "DIGI-170",
  "ext": "mp4",
  "plainSize": 5368709120,
  "sourceMtime": 1735531200,
  "encryptedName": "a8f3c9d2e1b4.bin",
  "cipherSize": 5368709144,
  "algorithm": "AES-128-CTR",
  "baseNonceHex": "00112233445566778899aabbccddeeff",
  "strmName": "DIGI-170.strm",
  "faststartApplied": true,
  "createdAt": "2026-12-30T14:20:00+08:00"
}
```

*(注：`manifest.jsonl` **严禁包含密钥**。)*

---

## 4. 功能需求（一条龙流水线）

### 4.1 扫描与过滤
- 支持输入**单个视频文件**或**递归目录**；
- 默认视频后缀白名单：`mp4, mkv, mov, avi, wmv, flv, ts, m2ts, webm, m4v`；
- 忽略隐藏文件（`.` 开头）、临时文件（`.part`、`.tmp`）；
- 增量去重：若 `manifest.jsonl` 中已存在相同 `sourcePath + plainSize + sourceMtime` 且目标 `.bin` 与 `.strm` 均存在，自动跳过（支持 `--force` 强制重做）。

### 4.2 MP4 `faststart` 预检与无损前置
- 仅对 `.mp4` / `.mov` / `.m4v` 检查顶级 box 顺序；
- 若 `moov` 位于 `mdat` 之后（且本机检测到 `ffmpeg` 且未传 `--no-faststart`）：
  - 执行 `ffmpeg -y -i <src> -c copy -movflags +faststart <tmp_faststart.mp4>`（纯拷贝不重编码）；
  - 成功后加密 `<tmp_faststart.mp4>`，加密完成立即删除临时文件；
  - 若 `ffmpeg` 不可用或执行失败：记录告警并降级直接加密原文件，不中断流水线。
- MKV 等容器直接跳过此步。

### 4.3 流式加密与原子写入
- 分块大小建议 `4 MiB`（`4 * 1024 * 1024`），保证任意 5GB/50GB 视频内存占用恒定 `< 64 MB`；
- 先写入 `encrypted/<name>.bin.part`，全部完成并 `fsync` 后再原子 `rename` 为 `encrypted/<name>.bin`；
- 终端实时显示：文件名、进度百分比、实时吞吐（MB/s）、ETA、总体 `已完成/总数`；
- 加密完立即写出 `strm/<title>.strm` 并追加 `manifest.jsonl`。

### 4.4 自检校验（`verify`）与兜底还原（`decrypt`）
- **`verify`**：
  - 校验魔数 `NXENC1\0\0` 与 `cipher_size == 24 + plain_size`；
  - 抽取 **3~5 个任意偏移区间**（含开头 `0`、跨 16 字节边界如 `plain_offset = 17`、正中位置、末尾 `plain_size - 4096`），按第 2.3 节规则随机寻址解密并与原文件字节逐字节比对；
  - 加密命令支持 `--verify` 在每个文件加密后自动执行上述快速抽检（耗时 < 0.1s）。
- **`decrypt`**：
  - 支持单文件还原：`decrypt --key <key> --in a8f3c9d2e1b4.bin --out DIGI-170.mp4`；
  - 支持按 `manifest.jsonl` 批量还原整个目录。

### 4.5 CLI 命令设计（MVP 必做）

```bash
# 1. 生成 32 字节 AES-256 随机密钥（如选择复用 16 字节 master.key 可跳过）
nxenc keygen --out master.key

# 2. 一条龙批量处理（扫描 -> faststart -> 加密 -> 生成 strm -> 台账 -> 抽检）
nxenc run \
  --input /path/to/raw_videos \
  --output /path/to/out_bundle \
  --key /path/to/master.key \
  --verify

# 3. 单独校验某文件（支持验证随机 Seek 解密一致性）
nxenc verify --key master.key --source DIGI-170.mp4 --encrypted out/encrypted/xxx.bin

# 4. 完整解密还原（防锁死兜底）
nxenc decrypt --key master.key --in out/encrypted/xxx.bin --out restored.mp4

# 5. 查看台账映射
nxenc list --manifest out/manifest.jsonl
```

### 4.6 可选 Phase 2：本地 Web / 桌面 UI
- 选择源目录与输出目录、指定密钥文件；
- 可视化进度条、速度、失败列表与重试按钮；
- 表格展示 `原片名 ↔ 随机密文名 ↔ .strm 状态`，支持搜索。

---

## 5. 非功能与安全要求

| 维度 | 要求 |
| :--- | :--- |
| **性能** | 5 GB 视频在 NVMe SSD 加密耗时 ≤ 15s，HDD ≤ 90s；纯流式处理，峰值内存 ≤ 64 MB |
| **磁盘预检** | 批处理前检查输出盘剩余空间（至少 `max_file_size * (1.1 或 2.1 若需 faststart)`），不足时提前终止并提示 |
| **密钥安全** | 密钥仅通过 `--key` 文件路径或环境变量读取；禁止打印密钥内容或 hex；禁止写入日志、`.strm` 或 `manifest.jsonl` |
| **异常安全** | Ctrl+C / 崩溃退出时清理 `.part` 与临时 `faststart` 文件；源文件始终只读打开 |
| **跨平台与编码** | 支持 macOS / Windows / Linux；完整支持中文、日文、空格、括号等文件名 |
| **碰撞与同名冲突** | 若源目录不同子目录下存在同名视频（如两个 `DIGI-170.mp4`），`.strm` 输出告警并自动追加短后缀避免覆盖 |

---

## 6. 与 nxplayer 播放端对接契约

完成本打包工具后，nxplayer 端只需补齐约 150 行 `LocalCryptProxy` 即可无缝互通：

1. 复用已上线的 **`STRM` 媒体库模式**扫描 `strm/*.strm`（0 次接触大文件，标题天然为 `DIGI-170`）；
2. 读取 `targetRef` 若以 `nxenc://` 开头：
   - 解析出密文文件名（如 `a8f3c9d2e1b4.bin`）与 `ext`（如 `mp4`）；
   - 复用现有位置无关目录发现找到该文件的 `fsId` 并取 **1 个 `dlink`**（携 `User-Agent: pan.baidu.com`）；
   - 拉取密文前 **24 字节**（`Range: bytes=0-23`）校验魔数 `NXENC1\0\0` 并读取 `base_nonce`；
   - 启动本地代理 `http://127.0.0.1:<port>/crypt/<sessionId>.<ext>`：
     - 对 `Range: bytes=start-end`（明文范围）向上游请求 `Range: bytes=(start+24)-(end+24)`；
     - 响应头回填明文 `Content-Length` 与 `Content-Range`（减去 24 字节头偏移）及 `Accept-Ranges: bytes`；
     - 数据流按第 2.3 节规则实时 AES-CTR 解密后透传给 libmpv 硬解播放；
     - `401/403/410` 自动刷新 `dlink` 并从当前位置续拉；
3. 密钥直接复用 nxplayer 已有的 [hls_key_store.dart](file:///Users/xuenianxiang/github/nxplayer/lib/core/storage/hls_key_store.dart)（16 字节 `master.key` 对应 AES-128-CTR；同步扩展允许 32 字节 Hex 对应 AES-256-CTR）。
4. 存量旧 `.strm`（含 `media_<hex>`）继续走已跑通的 `LocalHlsProxy`，**新老两套共存**。

---

## 7. 推荐技术栈（供实现 AI 选择）

- **首选：Go 1.22+**（标准库自带 `crypto/aes` + `crypto/cipher`，**零外部依赖**，编译为 macOS/Windows/Linux 单一可执行文件，硬件 AES-NI 加速直接拉满）。
- **备选：Python 3.11+ + `cryptography`**（代码更短、开发极快，底层 OpenSSL 同样支持硬件 AES-NI 加速；需安装 `cryptography` 包）。

---

## 8. 验收标准（Acceptance Criteria）

1. **空文件 / 小文件 / 非对齐边界**：`0 B`、`1 B`、`15 B`、`16 B`、`17 B`、`100 KB` 文件加密 → 校验 → 完整还原，SHA-256 与原文件 100% 一致。
2. **随机 Seek 解密一致性**：针对 `plain_offset` 为 `0`、`1`、`15`、`16`、`17`、`plain_size // 2 + 3`、`plain_size - 7` 等任意偏移区间，按第 2.3 节局部解密的结果与原文件同区间字节 100% 一致。
3. **跨次随机性**：同一原片加密两次，生成的两个 `.bin` 文件 `base_nonce` 与整体 SHA-256 不同。
4. **密钥校验**：传入错误长度密钥（如 15/20/31 字节）时立即拒绝执行并返回非零退出码；传入错密钥时 `verify` 失败且报错清晰。
5. **幂等与断点**：连续运行两次 `nxenc run`，第二次自动跳过已成功文件；中途 Ctrl+C 终止不留污染的 `.bin`（仅清理 `.part`），且不改动源视频。
6. **大文件性能**：5 GB MP4 在 SSD 上 `run --verify` 全流程符合第 5 节指标，内存无持续增长。
7. **互通格式校验**：输出的 `.bin` 前 8 字节为 `4E 58 45 4E 43 31 00 00`，`.strm` 单行内容符合 `nxenc://<name>.bin?ext=<ext>&size=<plainSize>`，`manifest.jsonl` 中不含任何密钥信息。
