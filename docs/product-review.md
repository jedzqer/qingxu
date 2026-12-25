# 轻叙与开源聊天客户端的体验对照

本次对照依据三个项目的公开功能说明和轻叙源码，聚焦 Android 小屏阅读与 Windows 长对话。参考项目的功能清单不能说明下载量、使用体验或性能优劣。

## 用户完成一次任务时容易遇到的阻碍

| 场景 | 参考设计 | 轻叙的不足与本轮处理 |
| --- | --- | --- |
| 核对模型给出的资料 | [RikkaHub 支持多种搜索服务](https://github.com/rikkahub/rikkahub#-features)，[DeepChat 会在正文标出外部来源](https://github.com/ThinkInAIXYZ/deepchat#-main-features) | 轻叙已有引用编号，但点链接只能复制，读者还要手动粘贴到浏览器。本轮打通正文、表格、引用编号和来源列表的打开方式，并给来源保留独立复制按钮。 |
| 在手机上复用一小段代码 | [RikkaHub 支持代码高亮、表格和公式](https://github.com/rikkahub/rikkahub#-features)，[NextChat 可单独预览与复制生成内容](https://github.com/ChatGPTNextWeb/NextChat#roadmap) | 过去要在整条回答中手动选中代码。本轮为每个代码块显示语言，支持横向浏览、切换自动换行和单独复制。换行仅改变显示，复制保留缩进和空格。 |
| 控制搜索范围与费用 | [RikkaHub 提供 Tavily、Exa、Brave 等搜索选项](https://github.com/rikkahub/rikkahub#-features) | 轻叙当前只接入 Tavily。旧版图片加载开关只影响展示，用户看不出是否仍在检索图片。现在区分是否搜图与是否自动加载，并允许可用的模型合并发起多项查询。 |
| 从短问题延伸到长对话 | [NextChat 自动压缩对话历史](https://github.com/ChatGPTNextWeb/NextChat#features)，[DeepChat 可检查请求所含记录与令牌预算](https://github.com/ThinkInAIXYZ/deepchat#-tape--trace) | 轮数无法反映一段长文或多次工具返回的实际长度。本轮按模型限制估算请求大小，必要时压缩较早的轮次，保留本地原文。估算值仍可能与供应商的分词结果有偏差。 |
| 更换服务或设备 | [RikkaHub 支持通过二维码导入导出供应商](https://github.com/rikkahub/rikkahub#-features)，[DeepChat 将协议兼容性与供应商区分](https://github.com/ThinkInAIXYZ/deepchat#-supported-model-providers) | 轻叙已有 RikkaHub 备份导入，手动录入模型能力仍容易出错。本轮扩充预设，并提供能力查询。第三方目录查不到的自定义模型仍需用户核实。 |

## 后续建议与验收方法

1. **先验证换机恢复。** 为轻叙自身的对话和附件提供可导出、可预检的本地备份。默认排除密钥。用两个历史版本的样本测试恢复、重复导入和失败回滚，逐项比对分支、回复版本、引用和附件。
2. **让长对话的成本可以核对。** 在回复详情按需展示本轮模型、搜索次数、压缩轮数与供应商返回的实际用量。分别标明估算值和实测值，避免为诊断保存请求正文、密钥或搜索原文。
3. **加强长文阅读。** 验证代码高亮与公式渲染在深色、高对比度和放大字号下的可读性。先保障复制结果逐字一致。对模型生成的 HTML 和脚本继续按文本处理，网页只响应用户明确点击的链接。
