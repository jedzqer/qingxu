### 项目地址

https://github.com/jedzqer/qingxu

### 类别

人工智能

### 项目标题

轻叙，让 AI 长回答更好读的开源聊天客户端

### 项目描述

项目作者自荐。轻叙是基于 Flutter 开发的 Android 和 Windows AI 聊天客户端，重点打磨长回答的阅读体验。回复可穿插图片和图注，行程、教程可用时间线和步骤呈现，宽表格在窄屏转为纵向对比。用户可接入自己的模型服务，会话默认保存在本机。项目采用 MIT 许可，提供安装包与无需密钥的离线排版示例，模型和搜索服务可能收费。

### 亮点

- 围绕回复内容组织版式，支持正文配图、图注、指标、时间线、步骤和重点提醒。联网配图需要配置 Tavily 并开启图片搜索，由模型按需调用，效果取决于模型输出。
- 流式回复期间允许向上阅读，不强制滚动到底部。表格可随宽度转为纵向对比，兼顾手机和桌面。
- 提供 OpenAI Chat Completions、OpenAI Responses、Anthropic Messages、Google Gemini 协议适配。开发者可以参考 Flutter 原生组件与 Markdown 混合渲染、流式交互和模型工具调用的实现。
- 无需密钥即可体验时间线等排版。添加供应商时点击「填入离线测试地址（无需密钥）」，保存并选择离线模型，发送「阅读示例」或「流程示例」。离线示例不包含联网配图。

### 截图或演示视频

以下为排版示意，**并非应用截图**。湖畔图片是原创生成素材，不代表真实目的地或实际搜索结果，实际排版取决于模型输出。

![轻叙图文混排与时间线排版示意](https://raw.githubusercontent.com/jedzqer/qingxu/main/docs/reading-examples.png)

下载 https://github.com/jedzqer/qingxu/releases

项目展示 https://jedzqer.github.io/qingxu/
