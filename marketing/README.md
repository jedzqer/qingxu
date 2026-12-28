# 轻叙推广素材

本轮主题为「让 AI 回复像一篇好读的文章」，重点介绍图文混排、时间线和阅读体验。

## 可用素材

| 文件 | 用途 |
| --- | --- |
| `assets/reading-poster.png` | 1440 × 1080 宣传主图 |
| `assets/reading-share.jpg` | 1200 × 900 社区分享图 |
| `posts/launch-zh.md` | 开发者自荐长文 |
| `posts/short-zh.md` | 社区短介绍 |
| `../docs/reading-examples.png` | README 左右各半的展示图 |

上述图片均为排版示意，并非应用截图。左半展示图文混排，右半展示时间线和提醒。湖畔素材由图像生成工具原创生成，描绘虚构场景，不代表真实目的地或搜索结果。没有使用真实聊天或 API 密钥。示意图不证明某个模型一定会生成相同内容。

## 自动更新图片

在仓库根目录运行以下命令，默认使用 Windows 微软雅黑。其他系统通过两个字体参数指定已安装的中文常规和粗体字体文件。脚本只读写本地文件，不联网，不调用模型，不发帖。

```powershell
python -m pip install -r tools/marketing/requirements.txt
python tools/marketing/render.py
```

```text
python tools/marketing/render.py --font /path/to/regular.ttf --bold-font /path/to/bold.ttf
```

`docs/reading-examples.svg` 保留为自包含兼容副本，README 使用 PNG 以便跨平台稳定展示。更换宣传内容后修改生成脚本，再运行即可更新所有尺寸。

仓库还提供 `Generate marketing images` GitHub Actions 工作流，可手动运行并下载包含图片和文案的 `qingxu-marketing` 产物。工作流不提交文件、不发帖、不调用收费图像服务。需先将这些改动推送到 GitHub 才能运行，当前仅完成本地验证。

## 首轮发布安排

优先在已有账号的 V2EX「分享创造」、酷安和 Linux.do 合适栏目分享。使用开发者身份，按当地规则检查自荐限制、账号资格和图片要求，适当调整文章长度。以上为候选渠道，尚未逐站核实当前投稿规则，尚未对外发布。发布时把 Markdown 相对图片路径换为平台上传后的图片地址。

先发一篇介绍并收集反馈，再根据实际使用问题写后续教程。可围绕「手机上怎样读长表格」「AI 旅行回答里的配图与时间线」「流式输出时保持阅读位置」分别制作内容。避免重复群发或自动回复无关帖子。

本机 Git 配置了 Git Credential Manager，已通过 `git push --dry-run origin HEAD` 检查当前仓库的远程推送连接，检查未实际推送改动。GitHub CLI 未安装、浏览器未登录不代表 Git 没有认证权限。当前宣传改动尚未提交或推送，也尚未在社区发帖。GitHub API、仓库设置和其他社区的发布权限需分别确认。不要把凭据写入此目录。
