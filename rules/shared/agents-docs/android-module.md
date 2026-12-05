# 通法细节：Android / LSPosed 模块开发

> 2026-12-05 定稿。来源：realme 上写 aiunit-asr 模块（给录音机进程注入本地 ASR），因格式、作用域、编译方式、启用方式连返三次工。
> 触发词：LSPosed / Xposed / hook 安卓应用 / APK 打包 / 模块开发。

## 0. 真源（开工必读）

开工要求（可检查的动作，不是口号）：

- 动 LSPosed/libxposed 相关代码前，先读下表至少一处，并在 handoff/brief 里写三行：**读了哪个源 / 原文要点 / 对应本任务哪一条**。
- 不确定就查真源；**不许凭印象写 API 名、入口文件名、生命周期顺序**。
- 产物仍须过 `tools/verify-api.sh`；那是兜底闸门，不替代阅读。
- **优先级**：`libxposed/api` 源码 > `libxposed/example` 工程 > 本机 v0.5.4 模板 > wiki。wiki 只写到 API 101，凡 102 相关行为与源码冲突，一律以源码为准。

| 源 | URL | 用途 |
|---|---|---|
| ⭐ 官方开发指南 | https://github.com/LSPosed/LSPosed/wiki/Develop-Xposed-Modules-Using-Modern-Xposed-API | 模块格式、入口文件名、生命周期顺序、配置键；**只写到 API 101（2026-12-05 核实），102 差异以源码为准，不要当唯一权威** |
| ⭐ API 仓库（源码，最高权威） | https://github.com/libxposed/api | `io.github.libxposed.api` 源码与 README：依赖坐标 `compileOnly("io.github.libxposed:api:102.0.0")`、R8 规则、Javadoc 入口；`package-info.java`/`XposedModuleInterface.java` 里能搜到 `autoHotReload`、`exceptionMode` 等未公开键 |
| ⭐ 官方示例模块 | https://github.com/libxposed/example | 可直接对照的完整工程（Gradle + META-INF + 入口类） |
| ⭐ 本机可抄模板 | `/home/SQL916/projects/melody-unlock-xposed/` | 已在本机 CI 出过包：`build.sh`、`.github/workflows/`、`module/META-INF/xposed/`；用 `module-new` 整份复制改参数 |
| Javadoc | https://libxposed.github.io/api/ | 类型与回调签名 |
| 官方 helper 库 | https://github.com/libxposed/helper | 免手写反射/工具集的友好开发包 |
| 官方 service 库 | https://github.com/libxposed/service | 动态申请作用域、RemotePreferences/Remote Files、查框架版本 |
| 作用域说明 | https://github.com/LSPosed/LSPosed/wiki/Module-Scope | 静态/动态作用域 |
| 使用说明（中文） | https://github.com/LSPosed/LSPosed/wiki/%E5%A6%82%E4%BD%95%E4%BD%BF%E7%94%A8 | 用户侧入口 |

指南要点（2026-12-05 实读，原文摘录）：

- Java 入口用 `META-INF/xposed/java_init.list`（老式是 `assets/xposed_init`）；native 入口用 `META-INF/xposed/native_init.list`。文件放 `src/main/resources/META-INF` 由 Gradle 自动打包。
- 不再有 metadata：模块名用 `android:label`，描述用 `android:description`，作用域用 `META-INF/xposed/scope.list`（一行一个包名），模块配置用 `META-INF/xposed/module.prop`（Java properties 格式）。
- 入口 `implements io.github.libxposed.api.XposedModule`；构造器不再接收 `XposedInterface`/`ModuleLoadedParam`，框架自动 `attachFramework(XposedInterface)`；**不得在 `onModuleLoaded()` 之前做初始化**。
- Hook API 改为 OkHttp 风格拦截器链 `Hooker<T>` / `intercept(Chain<T>)`，返回 `HookBuilder` 配优先级与异常模式；框架不再提供 `XposedHelpers`，用 `libxposed/helper`。
- 资源 hook **已移除**；模块 App 自身不再被 hook。
- `module.prop` 公开文档只列 `minApiVersion`（必填）、`targetApiVersion`（必填）、`staticScope`（可选，表示用户不得把模块应用到 scope 之外的 app）。
- 动态作用域、跨 App 共享偏好/blob、查框架名与版本：注册 service listener，见 `libxposed/service`。

## 1. 模块格式：libxposed API 102

不要用老式 Xposed API（`IXposedHookLoadPackage` + `assets/xposed_init`）。现行格式：

- 入口类 `extends io.github.libxposed.api.XposedModule`，实现 `onModuleLoaded(ModuleLoadedParam)` / `onPackageLoaded(PackageLoadedParam)`；目标进程里用 `param.getDefaultClassLoader()` 取类。
- 元数据三件套放 `META-INF/xposed/`，由打包脚本 `cp -r module/META-INF build/pkg/` 带进 APK：
  - 模块**名**取 `android:label`、**描述**取 `android:description`，两者都必须在 `<application>` 上挂 `@string/…`（只在 `res/values/strings.xml` 里写字符串、Manifest 不引用 = 界面上没有名字/描述，`aapt dump badging` 也不会出现 `application-description`）。
  - `scope.list`：每行一个目标包名——**作用域必须写在这里**；漏写 = 管理器里没有作用域。
  - `java_init.list`：入口类全名。
  - `module.prop`：
    ```
    minApiVersion=102
    targetApiVersion=102
    staticScope=true
    ```
    > `exceptionMode`、`autoHotReload` 这两个键**不在公开文档里**，只在 API 源码（`api/src/main/java/io/github/libxposed/api/package-info.java`、`XposedModuleInterface.java`）能搜到；语义未核实前不要照抄。
- 参考实现（可直接抄骨架）：`~/projects/melody-unlock-xposed/` —— `build.sh`、`ci.sh`、`.github/workflows/build.yml`、`module/META-INF/`；用 `module-new <目录>` 整份复制并机械替换包名/名字。
- API stub：`~/projects/*/libs/libxposed-api-102.jar`。
- 产物闸门：`tools/verify-api.sh <apk>` 逐条查旧 API 引用、`assets/xposed_init`、`META-INF/xposed/` 三件套与 `apiVersion=102`；已接进 `build.yml`（上传 artifact 之前），失败即 job 失败。现成脚本：`~/eva-note/lsp-module/tools/verify-api.sh`。

## 2. 启用：寄生管理器 + 用户本人操作

- APK 装好后是**停用态**；启用/作用域/重启全部由用户本人完成。
- **不要安装 LSPosed 管理器 APK**。自 1.6.x 起 LSPosed 就没有「实体管理器」：manager 是**寄生**的，由 daemon 通过 Shell（`app_process`，伪装系统应用）拉起，`manager.apk` 留在模块目录里是被寄生加载用的，`pm install` 成普通应用属于早已弃用的做法，且会干扰寄生入口。
- 用户侧入口（按设备现况选）：拨号盘 `*#*#5776733#*#*`、常驻通知、桌面快捷方式、KernelSU/Magisk 模块动作（`action.sh` 广播 `android_secret_code://5776733`）。
- `lspctl`（`/data/adb/modules/zygisk_lsposed/lspctl`）依赖 Android runtime 与开发者模式，realme/Android 17 实测不可用；它自述也「不是稳定控制协议，别拿来做无人值守集成」。不要把它当常规入口，更不要拿它代用户启用。
- agent **禁止**改 `/data/adb/lspd/config/modules_config.db`，禁止任何「自动启用」手段。管理器（`manager.apk`）**永不装成普通应用**；**自建模块 APK 用 `pm install -r` 覆盖，不卸载**（卸载会丢 `modules_state`/`scope`，用户得重新启用）；不要装/卸用户的其它应用。
- 交付时只写「用户自己怎么打开管理器」，不替用户点、不替用户装。
- 真机验证：需要用户点一下时**只提示一次**（如「启用一下模块」）；禁止自动轮询等启用，禁止用 `am start`/`force-stop` 替用户拉起或强停 App，也不替用户点 UI。用户会配合，不要把「他没马上点」当成阻塞去绕。

## 3. 禁止本地编译

- **先找现成再写**：动手前看本机模板（`~/projects/melody-unlock-xposed/` 的 `dynaudio.yml`、`build.sh`、`module/META-INF/`）与官方 `libxposed/example`；有能用的就整份复制改参数，没有才自己写，并在 handoff 写明为什么现成的不适用。签名必须跨构建固定（模板的 `actions/cache` 做法），否则换签名=卸载重装=用户要重新启用。

- APK 一律 **GitHub Actions 出包**（私有仓库）；本地只写源码 + `build.sh` + workflow。
- 流程：`git push` → `gh run watch`（或 `ci.sh`）→ `gh run download` 取 artifact → `rsh host-android 'cat > /data/local/tmp/x.apk'` → `pm install -r --user 0`。
- 本地只允许校验类命令：`apksigner verify`、`unzip -l`、`aapt dump badging` 读取已有 APK。
- 禁在本机跑 `javac`/`d8`/`r8`/`aapt`/`aapt2`/`apksigner`/`zipalign`/`keytool` 生成产物。

## 4. 命名

- 通用工具/模块用**功能名**（如 `aiunit-asr`），不要绑定具体项目名（eva 之类）。包名、label、入口类、仓库名、产物名保持一致。

## 5. 逆向与调用面

- 先用 `dexsql` 拆 APK 拿到精确签名、参数语义、回调契约、完成判定，再写模块；smali 证据写进 handoff。
- 混淆名会随应用版本变：按类/方法签名定位，记录目标应用版本号（如录音机 17.9.6）。

## 6. 失败判据

- 同一路径连败 2 次停手报告，不盲目换版本/换方案。
- 环境类失败（注入、SELinux、权限）先定位根因（日志/avc/kernel 报错）再决定下一步；不要用「关 SELinux」当默认手段，需用户单独批准。