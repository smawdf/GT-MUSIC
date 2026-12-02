# 全流程截图：发现页底部 / 播放页 / 选集抽屉 / 书架 / 设置 / 音源抽屉
$ErrorActionPreference = 'Stop'
$adb = "D:\Android\Sdk\platform-tools\adb.exe"
$dev = "emulator-5554"
$out = "D:\kaifa\pingshu_app\shots"
New-Item -ItemType Directory -Force -Path $out | Out-Null

function Shot([string]$name) {
  & $adb -s $dev shell screencap -p /sdcard/_s.png | Out-Null
  & $adb -s $dev pull /sdcard/_s.png "$out\$name.png" 2>&1 | Out-Null
  Write-Output "  $name"
}
function Tap([int]$x, [int]$y) { & $adb -s $dev shell input tap $x $y | Out-Null; Start-Sleep -Milliseconds 700 }

# 底栏（1080 宽）：发现 x=185 / 正在听 x=415 / 书架 x=645 / 设置 x=880，y=1782
$TAB_Y = 1782
$TB = 185; $TP = 415; $TS = 645; $TT = 880
$TOPBTN_X = 940; $TOPBTN_Y = 175

Write-Output "--- 发现页 ---"
# 滑到列表真正到底（滚两次），验证最后一条不被浮动条遮挡
1..3 | ForEach-Object {
  & $adb -s $dev shell input swipe 540 1300 540 500 260 | Out-Null
  Start-Sleep -Milliseconds 420
}
Start-Sleep -Milliseconds 900
Shot "s3_discover_tail"

Write-Output "--- 正在听 ---"
Tap $TP $TAB_Y
Start-Sleep -Seconds 4
Shot "s4_play"

Write-Output "--- 选集抽屉 ---"
Tap $TOPBTN_X $TOPBTN_Y
Start-Sleep -Milliseconds 900
Shot "s5_eps"
& $adb -s $dev shell input swipe 540 1500 540 700 320 | Out-Null
Start-Sleep -Milliseconds 700
Shot "s6_eps_scroll"
Tap 540 400            # 关遮罩
Start-Sleep -Milliseconds 600

Write-Output "--- 书架 ---"
Tap $TS $TAB_Y
Start-Sleep -Milliseconds 900
Shot "s7_shelf"

Write-Output "--- 设置 ---"
Tap $TT $TAB_Y
Start-Sleep -Milliseconds 900
Shot "s8_set"

Write-Output "--- 音源抽屉 ---"
Tap $TOPBTN_X $TOPBTN_Y
Start-Sleep -Milliseconds 900
Shot "s9_src"
Tap 540 400
Start-Sleep -Milliseconds 600

Write-Output "--- 回发现 ---"
Tap $TB $TAB_Y
Start-Sleep -Milliseconds 800
Write-Output "done"
