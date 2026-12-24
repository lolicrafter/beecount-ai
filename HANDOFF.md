# BeeCount AI 定制版交接与重装手册（HANDOFF）

> 本仓库基于上游 [TNT-Likely/BeeCount](https://github.com/TNT-Likely/BeeCount)（基线 commit `6902131`）定制修改，遵循原始 **BSL 1.0 协议**（见 [LICENSE](LICENSE)）：非商业个人使用、学习研究与修改公开源码完全免费，并保留原版权声明。

## 1. 为什么做这个定制版？

官方原版 BeeCount 内置的 AI Agent 工具设计偏向保守（`query_transactions` 最多 20 条、无排序/无备注关键词搜索、执行轮次上限低），导致即使接入强模型也只能复读月度汇总，无法判断峰值原因或做跨年度现金流交叉分析。

本定制版的核心目标：**在严格保持只读和当前账本隔离的前提下，放开本地 AI Agent 的深度查账能力。**

---

## 2. 本次定制改动清单

| 文件 | 改动说明 |
| :--- | :--- |
| `lib/agent/tools/local_agent_tool_catalog.dart` | 新增 `run_readonly_sql` 工具定义（含 `current_ledger_tx` 视图 17 列完整字段说明）；将 `query_transactions` 单页 `limit` 上限从 `20` 放宽至 `100` |
| `lib/agent/tools/local_agent_tools.dart` | 新增 `LocalAgentToolGateway.runReadonlySql`；实现 `validateReadonlySql` 严格只读校验（剥离注释与单引号字面量后，仅允许单条 `SELECT`/`WITH ... SELECT`，拦截分号多语句及 `INSERT/UPDATE/DELETE/DROP/ALTER/CREATE/REPLACE/TRUNCATE/ATTACH/DETACH/PRAGMA/VACUUM/REINDEX/SAVEPOINT/RELEASE/ROLLBACK/BEGIN/COMMIT`）；执行前动态创建按当前 `ledger_id` 隔离的临时视图 `temp.current_ledger_tx`（兼容 integer 秒与 ISO 文本时间戳，含 `ledger_amount`、`category_name`、`parent_category_name`、`account_name`、`to_account_name`、`note`、`happened_at_local`、`happened_date`、`happened_month`、`happened_year`、`exclude_from_stats`、`exclude_from_budget`、`tags`）；结果上限 `200` 行，SQL 错误返回 `retryable: true` 供模型自动修正；`_maximumRows` 放宽至 `100` |
| `lib/agent/policy/p0_agent_policy.dart` | 将 `run_readonly_sql` 加入 `readTools` 只读白名单 |
| `lib/agent/permission/agent_tool_permission.dart` | 将 `run_readonly_sql` 注册为 `alwaysAllow`、`mutatesLocalData: false` |
| `lib/agent/model/native_tool_agent_model.dart` | 将 `run_readonly_sql` 加入 `_ledgerScopedTools` |
| `lib/agent/runtime/agent_execution_settings.dart` | 放宽执行深度：`standardTurns = 8`、`maximumTurns = 16`、`maximumToolCalls = maximumModelTurns + 6`；自动模式分析/复盘/诊断类提问给 `12 轮 / 18 次调用`（常规 `8 轮 / 12 次调用`） |
| `lib/pages/ai/assistant/bindings/assistant_settings_controls.dart` | 设置页深度四档同步调整为 `[2, 8, 12, 16]` |
| `lib/agent/model/agent_prompt_builder.dart` | 升级 `nativeSystemPrompt`，引导模型优先使用 `run_readonly_sql` 从「经常性收入 vs 一次性回血」「大额/债务 vs 日常月均」「峰值 Top N 明细与备注归类」等维度查透数据后再作答 |
| `test/agent/readonly_sql_tool_test.dart` | 新增单元测试：覆盖只读校验拦截、跨账本隔离、本地日期格式化、标签拼接、聚合截断与错误重试 |
| `test/agent/` 其余 5 个测试文件 | 同步更新旧版硬编码断言（20→100 条、4/8→8/16 轮、9→10 工具、Prompt 新文案）与 `_FakeGateway` |

### `temp.current_ledger_tx` 视图字段（17 列）

`id`, `type`, `amount`, `ledger_amount`, `currency`, `category_name`, `parent_category_name`, `account_name`, `to_account_name`, `note`, `happened_at_local`, `happened_date`, `happened_month`, `happened_year`, `exclude_from_stats`, `exclude_from_budget`, `tags`

统计口径默认过滤：`WHERE exclude_from_stats = 0`。

---

## 3. 若干年后换新手机：重装与数据恢复指南

### 包名与共存说明
- 当前构建使用 `dev` 风味，包名 **`com.tntlikely.beecount.dev`**，可与官方版（`com.tntlikely.beecount`）共存安装。
- **签名提示**：如果将来换新电脑重编且没有保留旧 `android/ci-debug.keystore`，新 APK 签名会与旧机不同：
  - **换新手机**：直接全新安装，不受影响。
  - **旧手机覆盖安装**：请先完成云同步或导出 CSV 备份，卸载旧版后再安装新版。

### 快速恢复流程
1. **安装 APK**：从 GitHub Releases（若已上传）或按第 4 节重新编译安装 `arm64-v8a` APK。
2. **首次初始化**：打开 App，选择与你的账本一致的分类模式（如「一级分类模式」）。
3. **恢复账本数据**（二选一）：
   - **云同步恢复（推荐）**：`我的 → 云服务 → 添加自定义云服务`，重新填入你的 WebDAV / S3 / Supabase 等同步地址与凭据（不在本仓库保存），拉取最新账本。
   - **本地 CSV 恢复**：`我的 → 数据管理 → 导入数据`，选择 UTF-8 标准 12 列 CSV 备份。
4. **恢复 AI 能力**：`我的 → 智能记账`，填入 OpenAI 兼容的 `Base URL`、`API Key` 与模型名称（API Key 仅保存在设备本地，不会随云同步上传）。
5. **校准与记账习惯**：
   - 校准账户真实余额：`资产 → 点开账户 → 修改余额 → 仅修改余额`（不会产生假收支污染报表）。
   - 历史平账、借还本金等非真实消费/收入记录：编辑该笔 → 更多选项（账单标记）→ 勾选 **「不计入收支」**（AI 默认按 `exclude_from_stats = 0` 排除）。

---

## 4. 重新编译 Android APK 与 iOS 无签名 IPA

### 方式一：GitHub Actions 云端一键双端构建（最推荐）

仓库已内置 [`.github/workflows/build-custom.yml`](.github/workflows/build-custom.yml)（已移除依赖上游私有环境的旧工作流），无需在本地安装 Xcode 或 Flutter：

1. 打开仓库的 **Actions → Build Custom Android & iOS (SideStore) → Run workflow**（或直接推送匹配 `v*-ai*` 的 Git 标签）。
2. 按需填写 `release_tag`（如 `v1.0.0-ai-sql`）并勾选 `build_android` / `build_ios` / `upload_to_release`。
3. 完成后，以下两个产物会自动挂载到对应的 GitHub Release：
   - **Android（`arm64-v8a`）**：`beecount-ai-arm64-dev-release.apk`（包名 `com.tntlikely.beecount.dev`，构建前自动跑 `flutter test test/agent/`）。
   - **iOS（SideStore / LiveContainer 无签名版）**：`beecount-ai-ios-unsigned-sidestore.ipa`。
     - 在打包阶段自动移除临时产物里的 `PlugIns/` 小组件扩展和 `embedded.mobileprovision`（**不修改业务源码**），让免费 Apple ID 只占 1 个 App ID，可直接导入 SideStore 独立上桌面或放进 LiveContainer。
     - iOS 侧载不支持 iCloud，跨端同步继续使用 WebDAV / S3 / Supabase 即可。

### 方式二：本地从源码编译 Android APK

#### 精确工具链要求（重要）
- **Flutter `3.27.3`（Dart `3.6.1`）**：`pubspec.yaml` 中多个依赖锁定在此版本，使用更高版本 Flutter 会导致 `pub get` 依赖冲突。
  ```bash
  mkdir -p ~/.local
  git clone --branch 3.27.3 --depth 1 https://github.com/flutter/flutter.git ~/.local/flutter-3.27.3
  ```
- **JDK 17**（Gradle 要求 Java 17）。
- **Android SDK**（需要 `platforms;android-36`、`platforms;android-34` 与 `build-tools;36.x`；Gradle 可在构建时自动下载）。

### 标准验证与构建命令
```bash
git clone https://github.com/lolicrafter/beecount-ai.git
cd beecount-ai

export PATH="$HOME/.local/flutter-3.27.3/bin:$PATH"
export ANDROID_HOME="$HOME/Library/Android/sdk"   # Linux/Windows 请按实际路径调整
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export BEECOUNT_APK_ABI="arm64-v8a"
# 注意：不要设置 BEECOUNT_LOCAL_AI=1（除非需要额外编译本地 llama.cpp .so）

flutter pub get
flutter analyze lib/agent lib/pages/ai/assistant/bindings/assistant_settings_controls.dart test/agent/
flutter test test/agent/
flutter build apk --release --flavor dev
```

- **产物路径**：`build/app/outputs/flutter-apk/app-dev-release.apk`
  - 若未配置 `android/key.properties`，Gradle 会自动生成临时 `android/ci-debug.keystore` 完成签名（`.gitignore` 已忽略，切勿提交）。
- **USB 安装命令**：
  ```bash
  adb install -r build/app/outputs/flutter-apk/app-dev-release.apk
  ```

### 国内网络踩坑：Gradle 访问 `dl.google.com` TLS 握手中断
如果遇到 `Could not GET 'https://dl.google.com/dl/android/maven2/...'` 或 `Remote host terminated the handshake`，可临时创建 `~/.gradle/init.d/zzz-aliyun-mirror-temp.gradle` 重定向到阿里云镜像：

```groovy
def aliyunGoogle = 'https://maven.aliyun.com/repository/google'
def aliyunPublic = 'https://maven.aliyun.com/repository/public'
def aliyunGradlePlugin = 'https://maven.aliyun.com/repository/gradle-plugin'

def rewriteRepos = { RepositoryHandler repos ->
    repos.all { ArtifactRepository repo ->
        if (repo instanceof MavenArtifactRepository) {
            def u = repo.url?.toString() ?: ''
            if (u.startsWith('https://dl.google.com/dl/android/maven2') || u.startsWith('https://maven.google.com')) {
                repo.setUrl(aliyunGoogle)
            } else if (u.startsWith('https://repo.maven.apache.org/maven2') || u.startsWith('https://jcenter.bintray.com')) {
                repo.setUrl(aliyunPublic)
            } else if (u.startsWith('https://plugins.gradle.org/m2')) {
                repo.setUrl(aliyunGradlePlugin)
            }
        }
    }
}

settingsEvaluated { settings ->
    rewriteRepos(settings.pluginManagement.repositories)
    rewriteRepos(settings.dependencyResolutionManagement.repositories)
}

allprojects { project ->
    rewriteRepos(project.buildscript.repositories)
    rewriteRepos(project.repositories)
}
```

构建时先执行 `./android/gradlew -p android --stop` 并取消代理环境变量（`unset http_proxy https_proxy all_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY GRADLE_OPTS`），**构建结束后务必删除该临时文件**。

---

## 5. 账单 CSV 标准格式备忘

- **编码与分隔**：`UTF-8` 无 BOM、标准逗号 `,` 分隔、`LF`（`\n`）换行。
- **表头（严格 12 列）**：
  ```csv
  类型,分类,二级分类,金额,币种,账户,转出账户,转入账户,备注,时间,标签,附件
  ```
- **格式注意**：
  - `金额` 必须是无符号正数、保留两位小数（收支方向由 `类型` 列决定）。
  - `时间` 格式统一为 `YYYY-MM-DD HH:mm:ss`。
  - `备注` **严禁包含 `\r` 或 `\n` 换行符**（BeeCount 的 `CsvParser` 会先按 `\n` 拆行再解析列）。

---

## 6. 同步上游 BeeCount 新版本

```bash
git remote add upstream https://github.com/TNT-Likely/BeeCount.git   # 首次配置
git fetch upstream
git rebase upstream/main   # 或 git merge upstream/main

# 解决潜在冲突后重跑验证
flutter analyze lib/agent test/agent/
flutter test test/agent/
```
