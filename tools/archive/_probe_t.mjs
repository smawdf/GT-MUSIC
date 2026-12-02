const UA = 'Mozilla/5.0 (Linux; Android 13; SM-G991B) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/[IP] Mobile Safari/537.36';
const u = 'https://tingshu.kuwo.cn/tingshu/api/search/Search?pn=1&rn=12&type=album&version=[IP]&kweexVersion=1.0.2&wd=' + encodeURIComponent('相声伴眠');
const o = await (await fetch(u, { headers: { 'User-Agent': UA, Accept: 'application/json' } })).json();
for (const e of (o?.data?.data || []).slice(0, 12)) {
  console.log(JSON.stringify({ id: e.albumId, songTotal: e.songTotal, albumName: e.albumName, title: e.title, artist: e.artistName }));
}
console.log('\n--- 单集专辑：albumName vs title ---');
const u2 = 'https://tingshu.kuwo.cn/tingshu/api/search/Search?pn=1&rn=6&type=album&version=[IP]&kweexVersion=1.0.2&wd=' + encodeURIComponent('郭德纲于谦超清相声伴眠专享');
const o2 = await (await fetch(u2, { headers: { 'User-Agent': UA, Accept: 'application/json' } })).json();
for (const e of (o2?.data?.data || []).slice(0, 3)) console.log(JSON.stringify({ id: e.albumId, songTotal: e.songTotal, albumName: e.albumName, title: e.title, artist: e.artistName, playCnt: e.playCnt }));
