import io
import os

P = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), 'lib', 'state.dart')
lines = io.open(P, encoding='utf-8').read().split('\n')

start = next(i for i, l in enumerate(lines) if l.strip().startswith('static const metas'))
end = next(i for i in range(start, len(lines)) if lines[i].strip() == '];')

BOOKS = [
    ('b1', '白眉大侠', '单田芳', '传统武侠',
     '宋仁宗年间，白眉大侠徐良、玉面小达摩白云瑞平定江湖宵小的武侠巅峰巨作。', 320),
    ('b2', '乱世枭雄', '单田芳', '近代演义',
     '东北王张作霖父子传奇一生，民国军阀混战，波澜壮阔的近代评书经典。', 485),
    ('b3', '三侠剑', '单田芳', '侠义公案',
     '胜英胜三爷一口鱼鳞紫金刀，会斗萧金台，镖局群侠锄奸扶弱之传奇。', 400),
    ('b4', '三国演义', '单田芳', '经典历史',
     '单田芳评书经典演绎，桃园结义、赤壁鏖兵，运筹帷幄决胜千里。', 125),
    ('b5', '岳飞传', '刘兰芳', '忠烈传奇',
     '精忠报国、枪挑小梁王，评书界旷世绝响，万人空巷的忠烈传奇。', 199),
    ('b6', '隋唐演义', '单田芳', '隋唐英雄',
     '秦琼卖马、贾家楼十三友结义，瓦岗寨众英雄反抗暴隋的传奇史诗。', 230),
    ('b7', '童林传', '单田芳', '传统公案',
     '童林童海川震八方紫面昆仑侠，雍正剑侠图中最脍炙人口的长篇巨制。', 300),
    ('b8', '龙虎风云会', '单田芳', '武侠续书',
     '白眉大侠的续书：群雄大破通天观，三教争雄，苦计老君堂再起风云。', 320),
    ('b9', '薛家将', '单田芳', '忠烈传奇',
     '薛仁贵蒙冤三赴法场，薛丁山征西挂帅，一门忠烈的家族传奇。', 180),
    ('b10', '铁伞怪侠', '单田芳', '传统武侠',
     '宋徽宗年间铁伞仙师徒锄奸扶弱，风波亭后的江湖恩怨与家国旧事。', 160),
    ('b11', '燕王扫北', '单田芳', '经典历史',
     '明成祖朱棣靖难起兵、扫北平边，评书演绎的明代开国风云。', 70),
    ('b12', '大唐侠女', '刘兰芳', '侠义公案',
     '单玲玉女扮男装挂帅出征，雁门关一战退敌救民，侠骨柔肠报国传奇。', 66),
]

out = [
    '  /// 书目元信息。回数不写死，一律读 db[id].total。',
    '  ///',
    '  /// 这里的 episodesCount 只是「db 还没加载完」时的占位，必须跟',
    '  /// assets/audio_db.json 的 total 一致，否则首帧会闪一个错数。',
    '  ///',
    '  /// 数据源已从酷我专辑改为「飞鸟/小吟」(mekui) 源：酷我专辑对绝大多数',
    '  /// 长篇评书只放第 1 回完整音源，其余回目一律是 181521 字节的试听残片。',
    '  /// b5《岳飞传》源站把第 12 回重复上传、缺第 13 回，故为 199 回（不编造补回）。',
    '  static const metas = <BookMeta>[',
]
for bid, title, artist, cat, desc, n in BOOKS:
    out += [
        '    BookMeta(',
        "      id: '%s'," % bid,
        "      title: '%s'," % title,
        "      artist: '%s'," % artist,
        "      category: '%s'," % cat,
        "      desc: '%s'," % desc,
        '      episodesCount: %d,' % n,
        '    ),',
    ]
out.append('  ];')

lines[start:end + 1] = out
io.open(P, 'w', encoding='utf-8').write('\n'.join(lines))
print('metas 已替换为 %d 本' % len(BOOKS))
