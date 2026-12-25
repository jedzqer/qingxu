const processSample = '''旅行相册可以按地点整理。以这组 **120 张照片** 为例，还剩不到一半就能整理完。

```qingxu
{"type":"group","items":[{"type":"metrics","items":[["已整理",72,"张"],["待整理",48,"张"]]},{"type":"progress","items":[["整理进度",60]]}]}
```

```qingxu
{"type":"steps","title":"整理旅行相册","items":[["按地点分组","组内按拍摄时间排列。"],["挑出代表画面","每组留一张全景，再选一两张特写。"],["串成相册","用出发和返程的照片做首尾，补上图注。"]]}
```

```qingxu
{"type":"details","title":"相似的照片怎么选？","content":"放大看看主体是否清晰，再比较构图和神态。拿不准时，先把喜欢的版本加入收藏，保留原片。"}
```''';

/// Shared by the offline model and the in-memory Flutter previews.
const readingSample = '''推荐**走湖畔木桥，回码头看落日**。带上水、薄外套，穿一双好走的鞋就够了。

```qingxu
{"type":"metrics","items":[["往返",2,"公里"],["步行",40,"分钟"],["难度","轻松"]]}
```

```qingxu
{"type":"steps","title":"湖畔木桥散步路线","items":[["从码头出发","沿湖向北走，在旧灯塔旁转入木栈道。","16:00"],["木桥看芦苇","下午的侧光正好，桥边有长椅可以歇脚。","16:20"],["原路返回","顺着木栈道走回码头，在岸边等日落。","16:40"]]}
```

```qingxu
{"type":"notice","level":"important","title":"给回程留点天光","content":"湖边小路没有路灯。**日落前半小时**就往回走，雨后尽量避开湿滑的木桥。"}
```

## 其他路线

| 路线 | 往返 | 路程 |
| --- | ---: | ---: |
| 湖心亭 | 20 分钟 | 1 公里 |
| 松林步道 | 90 分钟 | 5 公里 |

```qingxu
{"type":"details","title":"下雨怎么办？","content":"出发前在[中国天气网](https://www.weather.com.cn/)查看当地预报。下雨时可以去码头旁的旧书亭避雨。"}
```

## 随身带些什么

```qingxu
{"type":"comparison","columns":["物品","什么时候用","怎么选"],"rows":[["薄外套","傍晚靠近水面时风会变凉","轻便防风，能塞进小包"],["水壶","沿途补水，松林里没有小卖部","装满水再出发"]]}
```

```qingxu
{"type":"question","questions":[{"title":"你打算什么时候出发？","type":"single","options":["清晨","下午"]},{"title":"沿途想做什么？","type":"multiple","options":["拍照","野餐","看日落"]}]}
```''';
