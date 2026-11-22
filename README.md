# 世界覆写 / World Override

《世界覆写》是一款像素横版动作游戏原型。这个 Demo 想验证玩家能否在游玩的过程中，用自然语言请 AI 实时改造自己所在的游戏世界。

玩家可以描述想创造的物品、招式或装置，也可以提出对场景和规则的改动。造物者把描述转换成可执行的方案并报价，玩家确认后支付游戏内货币「异常值」，改动随即进入当前世界。我们想让玩家体验到「这是我的世界」，可以按自己的想法改变环境和玩法，再带着自己的造物继续探索和战斗。

未来，物品的外观、动画、特效和声音都可以尝试在后台按需生成，再交给引擎在游玩过程中加载。考虑到生成成本和响应时间，这次试验复用了部分预制素材和像素图鉴，优先验证从玩家提出想法、支付异常值，到改动实际生效的完整过程。

当前原型包含雨夜街区、弹反战斗、造物者和可扩建关卡。完整 Demo 的构想见[开发计划](docs/development-plan.md)。

## 快速开始

安装 [Godot 4.7.2](https://github.com/godotengine/godot/releases/tag/4.7.2-stable)，在项目根目录执行以下命令。离线模式可以体验维护通道、基础照明和战斗。

```sh
godot --headless --path game --editor --import
godot --path game -- --fresh --offline
```

**A / D** 移动，**空格**跳跃，**Shift** 空中冲刺，**J** 拔刀，**K** 弹反，**E** 规则骇入，**Esc** 菜单。靠墙下落时朝墙按住方向键可以减速，再按空格反蹬。

### 启用造物者

1. 安装 [uv](https://docs.astral.sh/uv/getting-started/installation/) 并运行 `uv sync --locked`。
2. 下载固定版本的 [Pixel Art Atlas ZIP](https://huggingface.co/datasets/Angais/pixel-art-atlas-1.4m/resolve/bf78f8c8cbafa6d07718111a94d41e2dd79ddaa7/pixel-art-16x16-1.4m.zip)，将约 259 MB 的压缩包原样放在项目根目录。也可以用 `CREATOR_ATLAS_ZIP` 指定路径。SHA-256 为 `6c9771d1f0db422d7f360f3104bef1fc3cfebf87b6caba2dc7b1a6c1bcb7f24b`。
3. 在终端输入自己的 OpenAI API Key 并启动后端。下列命令适用于 Bash，输入密钥时终端不会回显。

   ```bash
   read -rsp 'OpenAI API Key: ' llm_key && printf '\n' &&
     OPENAI_API_KEY="$llm_key" uv run --locked python -m creator.server serve --warm-atlas
   unset llm_key
   ```

4. 在另一个终端运行 `uv run --locked python -m creator.server issue local 20 --days 1` 签发本地试玩码。运行 `godot --path game`，在开场输入试玩码。进游戏按 **E** 描述想要的覆写。

默认模型是 [gpt-4.1-mini](https://developers.openai.com/api/docs/models/gpt-4.1-mini)。使用其他兼容 Chat Completions 的 LLM 时，设置 `CREATOR_GATEWAY_URL`（API 基础地址）、`CREATOR_GATEWAY_MODEL` 和该服务商的 `CREATOR_GATEWAY_KEY`。使用 `CREATOR_AGENT=1` 启用 Aether 多步报价。

## 可以试试

- 「生成一盏跟着我的灯」，确认后带着光源穿过维护通道。
- 「完美弹反时发射一颗冰球，只有这颗冰球击中敌人才让敌人减速，同时让我加速一秒」。之后可以只改命中后的加速。
- 「在街区后面接一段暴雨工业区，先探索，过出口后打一名突进兵」。新的地图段会接在现有街区后面。

造物者把输入编成结构化方案，后端校验并报价，玩家确认后由 Godot 执行配方。配方可以组合触发事件、条件、目标和动作，也可以将投射物命中或 Buff 到期接到下一步。玩法实现位于 `game/`，造物者后端位于 `creator/`，共用配方清单位于 `game/rules/`。

## 构建和素材

- 后端测试用 `uv run --locked python -m unittest discover -s creator/tests`。
- 网页导出需安装对应的 Godot 导出模板。先建立 `build/web/`，再运行 `godot --headless --path game --export-release Web ../build/web/index.html`。启用造物者时，网页服务器需要把同源的 `/v1/` 请求转发给后端。
- 内置 [PixelFX 特效](game/assets/vfx/README.md) 已导出为 PNG。即时生成特效需要 Node 18 或更新版本，并将 `CREATOR_PIXELFX_DIR` 指向 [PixelFX 固定版本](https://github.com/patch-gg/pixelfx/tree/5294518ce7c72e48b6100a744596e0acf57f2826)的本地检出目录。
- 美术、配乐、字体、特效和图鉴的来源与许可见[素材鸣谢](docs/asset-credits.md)。
