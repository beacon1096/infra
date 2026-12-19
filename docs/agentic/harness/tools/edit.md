# edit：保留原生实现

Pi 原生 `edit` 接受 `path` 与 `edits: [{oldText, newText}, ...]`，对同一原始快照做多处匹配，要求唯一且不重叠，全部验证通过后才写入。实现优先精确匹配，再做有限的空白与 Unicode 归一化，处理 BOM 与换行风格，并以同文件写入队列减少自身并发互踩。

## 当前决策

保留 Pi 原生 `edit`，不预先同时暴露多套相似编辑工具，待收集到真实失败样本后再评估替换。

## 备选路线

- **Hash 锚点路线**（[pi-hashline-edit](https://github.com/RimuruW/pi-hashline-edit)、[pi-hashline-context-edit](https://github.com/obalado/pi-hashline-context-edit)）：读取文件时附带行锚点，编辑时引用锚点，减少复制旧文本并帮助发现过时上下文；后者额外提供基于读取快照的非重叠三方合并。
- **Patch 路线**（[pi-apply-patch](https://github.com/code-yeongyu/pi-apply-patch)）：为 GPT 提供 Codex 风格补丁编辑并切换原工具，但不能据此假定经 LiteLLM 调用的 Qwen 等模型支持相同协议，需要单独验证。

## 后续观察点

- 重点记录唯一匹配失败、重复块歧义、换行空白差异、读后文件变化以及多文件修改时的重试成功率。
- `huggingface/oppi` 的轨迹统计显示，编辑成功后返回带行号的精简 diff 可降低模型二次重读率，接受常见参数别名（如 `file_path`、`old_string`）可减少跨训练分布模型的参数报错。后续如在本地开源模型上频繁出现重读或参数错名，优先做薄包装，不替换底层匹配引擎。
