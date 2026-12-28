---
layout: default
title: 轻叙，让 AI 回复像一篇好读的文章
---

# 图文相伴，层次分明

轻叙是一款面向 **Android 和 Windows** 的开源 AI 聊天客户端，专注于回复的排版与阅读体验，支持 **WebDAV 云端增量同步**，方便在手机和电脑之间接着聊。

[下载 Android / Windows 安装包](https://github.com/jedzqer/qingxu/releases) · [查看开源项目](https://github.com/jedzqer/qingxu) · [使用指南](https://github.com/jedzqer/qingxu#快速开始)

![左侧展示湖畔配图、正文和图注，右侧展示路线指标、时间线和重点提醒](reading-examples.png)

*上图为排版示意，非应用截图，湖畔配图为原创生成素材。实际排版取决于模型输出。*

## 让长回答更容易读

- **图文混排**。配图穿插在正文中，带有图注，点按可查看完整原图。
- **清楚的层次**。行程沿时间线展开，方法按步骤呈现，重要信息通过指标和提醒突出。
- **适合手机的表格**。宽度不足时转成纵向对比，让内容自然换行。
- **保持阅读位置**。回复还在生成时，也可以安心向上翻阅。

## 手机上聊，电脑上接着聊

在「设置 → WebDAV 同步」连接自己的 WebDAV 服务，即可在 Android 和 Windows 之间同步对话。日常按变更上传，拉取时合并其他设备的更新，适合多台设备交替使用。图片和其他附件可以分别选择是否同步，还可按需开启端到端加密。

同步默认关闭。启用后，默认在回复成功保存后自动上传，启动时拉取，也可手动拉取或选择回到前台时拉取。应用打开期间不会定时拉取。模型和搜索服务密钥、应用偏好、草稿及阅读位置保留在本机。生成图片的原图不随 WebDAV 同步。

[查看多端同步配置与数据范围](https://github.com/jedzqer/qingxu#webdav-增量同步)

## 用自己的模型，按自己的节奏聊天

轻叙支持 OpenAI 兼容接口，以及 OpenAI Responses、Anthropic Messages 和 Google Gemini 协议，内置常用供应商预设。会话默认保存在本机，云同步按需开启。

客户端以 MIT 许可开源。模型和搜索服务可能产生费用，需要自行配置对应服务。

## 没有 API Key 也能先体验

在「设置 → 模型设置 → 添加供应商」中点击「填入离线测试地址（无需密钥）」并保存。回到聊天页选择离线模型，发送「阅读示例」或「流程示例」，即可体验时间线、指标和步骤排版。离线模型不请求模型服务，也不提供联网配图。

图文混排需要配置 Tavily，并开启联网搜索和图片搜索，由模型按需选择配图。HTML 卡片需另外开启对应设置。详细配置和隐私说明请阅读[项目使用指南](https://github.com/jedzqer/qingxu#联网搜索与配图)。

## 下载与反馈

[前往 GitHub Releases 下载轻叙](https://github.com/jedzqer/qingxu/releases)

欢迎[反馈问题或建议](https://github.com/jedzqer/qingxu/issues/new/choose)。分享截图前，请遮住 API Key 与私人聊天内容。
