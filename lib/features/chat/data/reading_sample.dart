/// Shared by the offline model and the in-memory Flutter previews.
const readingSample = '''半天时间，建议**沿湖走一小段，留点时间看落日**。带上水、薄外套和一双好走的鞋就够了。

## 选一条适合你的路线

| 路线 | 往返 | 路程 |
| --- | ---: | ---: |
| 湖畔木桥 | 40 分钟 | 2 公里 |
| 松林步道 | 90 分钟 | 5 公里 |

想拍照就去木桥，下午的侧光能照亮芦苇。喜欢安静的话，松林里有几处长椅。出发前可以在[中国天气网](https://www.weather.com.cn/)查看当地预报。

```qingxu
{"type":"notice","level":"important","title":"给回程留点天光","content":"湖边小路没有路灯。**日落前半小时**就往回走，雨后尽量避开湿滑的木桥。"}
```

## 随身带些什么

```qingxu
{"type":"comparison","columns":["物品","什么时候用","怎么选"],"rows":[["薄外套","傍晚靠近水面时风会变凉","轻便防风，能塞进小包"],["水壶","沿途补水，松林里没有小卖部","装满水再出发"]]}
```

```qingxu
{"type":"question","questions":[{"title":"你打算什么时候出发？","type":"single","options":["清晨","下午"]},{"title":"沿途想做什么？","type":"multiple","options":["拍照","野餐","看日落"]}]}
```''';
