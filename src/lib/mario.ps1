# ----------------------------------------------------------------- mario ----
# A little side-scrolling Mushroom Kingdom. All pixel paths and animation frames
# are built once; time alone determines the positions, including after a resize.
$MarioFx = New-SceneBackdrop
$MarioSky = New-SceneSky
$MarioSky.UseLayoutRounding = $true
$MarioSky.SnapsToDevicePixels = $true
$MarioPx = 1.0

# Keep the main panel quiet so that the usage figures remain easy to read.
$MarioGlow = New-SceneShape $MarioFx Rectangle 1 100 (New-Fade '#60A5FA' 0.10)
$MarioBackdropCoins = @()
for ($MarioI = 0; $MarioI -lt 5; $MarioI++) {
    $MarioBackdropCoins += New-ScenePixels $MarioFx @(
        '..gg..', '.g..g.', 'g.gg.g', 'g.gg.g', 'g.gg.g', '.g..g.', '..gg..'
    ) 2 @{ g = '#1FFACC15' }
}

$MarioClouds = @()
foreach ($MarioCloudSpec in @(@(0.12, 2, 0.10), @(0.53, 0, 0.07), @(0.90, 5, 0.12))) {
    $MarioCloud = New-ScenePixels $MarioSky @(
        '....wwww.......', '..wwwwwwww.....', '.wwwwwwwwwwww..', 'wwwwwwwwwwwwwww', '.wwwwwwwwwwwww.'
    ) 1.2 @{ w = '#FFCEDFF0' }
    $MarioCloud.Opacity = 0.43
    $MarioClouds += @{ c = $MarioCloud; fx = $MarioCloudSpec[0]; y = $MarioCloudSpec[1]; v = $MarioCloudSpec[2] }
}

$MarioHills = @()
foreach ($MarioHillSpec in @(@(0.15, 1.5), @(0.63, 1.1), @(0.98, 1.8))) {
    $MarioHill = New-ScenePixels $MarioSky @(
        '......ggg......', '.....ggggg.....', '....ggggggg....', '...ggggggggg...',
        '..gggdgggdggg..', '.ggggdgggdgggg.', 'ggggggggggggggg'
    ) $MarioHillSpec[1] @{ g = '#FF287A55'; d = '#FF184C3D' }
    $MarioHill.Opacity = 0.65
    $MarioHills += @{ c = $MarioHill; fx = $MarioHillSpec[0]; h = 7 * $MarioHillSpec[1] }
}

# A strip of brick tiles, with enough cached tiles for even the widest layout.
$MarioGround = New-SceneShape $MarioSky Rectangle 1 5 '#FF97532E'
$MarioGroundTiles = @()
for ($MarioI = 0; $MarioI -lt 48; $MarioI++) {
    $MarioGroundTiles += New-ScenePixels $MarioSky @(
        'hhhhhhhhhhhhhhhh', 'd......dd......d', 'dddddddddddddddd', '...dd......dd...', 'dddddddddddddddd'
    ) 1 @{ h = '#FFD99A57'; d = '#FF663C2C' }
}

$MarioPipe = New-ScenePixels $MarioSky @(
    'dddddddddddddd', 'dlggggggggglld', 'dlggggggggglld', 'dddddddddddddd',
    '..dlggggglld..', '..dlggggglld..', '..dlggggglld..', '..dlggggglld..',
    '..dlggggglld..', '..dlggggglld..', '..dlggggglld..', '..dlggggglld..'
) 1 @{ d = '#FF164B2F'; l = '#FFA3D94D'; g = '#FF43A33A' }

$MarioBlock = New-ScenePixels $MarioSky @(
    'dddddddddd', 'dyyyyyyyyd', 'dydddddyyd', 'dydyyddyyd', 'dyyyddyyyd',
    'dyyddyyyyd', 'dyyyyyyyyd', 'dyyddyyyyd', 'dyyyyyyyyd', 'dddddddddd'
) 1 @{ d = '#FF8F4C21'; y = '#FFFBC64D' }
$MarioBlock.RenderTransform = New-Object System.Windows.Media.TranslateTransform
$MarioCoin = New-ScenePixels $MarioSky @(
    '..gg..', '.gyyg.', 'gyhyyg', 'gyhyyg', 'gyhyyg', '.gyyg.', '..gg..'
) 1 @{ g = '#FFD69A24'; y = '#FFFACC15'; h = '#FFFFF3A0' }
$MarioCoin.RenderTransform = New-Object System.Windows.Media.ScaleTransform 1, 1, 3, 3.5

# Red cap, moustache, blue overalls and two running strides; the third frame jumps.
$MarioArtHead = @(
    '....rrrrr.......', '...rrrrrrrrr....', '...bbbssks......', '..bsbsssksss....',
    '..bsbbsssksss...', '..bbsssskkkk....', '....sssssss.....'
)
$MarioPalette = @{ r = '#FFF2483E'; b = '#FF663C29'; s = '#FFFFBE86'; k = '#FF28222B'; o = '#FF347BD2'; y = '#FFFFD969' }
$MarioFrames = @(
    (New-ScenePixels $MarioSky ($MarioArtHead + @(
        '...rrorr........', '..rrroorroorr...', '.ssrrooyoorrss..', '.sssroooooosss..',
        '....ooooooo.....', '...ooo..ooo.....', '..bbb....bbb....', '.bbbb....bbbb...'
    )) $MarioPx $MarioPalette),
    (New-ScenePixels $MarioSky ($MarioArtHead + @(
        '...rrorr........', '..rrroorroorr...', '.ssrrooyoorrss..', '.sssroooooosss..',
        '....ooooooo.....', '.....ooooo......', '.....bbboo......', '.....bbbbbb.....'
    )) $MarioPx $MarioPalette),
    (New-ScenePixels $MarioSky ($MarioArtHead + @(
        '.ssrrorr....ss..', '.ssrroorr..rss..', '..rrrooyoorrr...', '....ooooooo.....',
        '...ooooooo......', '..ooo...oobb....', '.bbb.....bbbb...', 'bbbb............'
    )) $MarioPx $MarioPalette)
)

function Step-Mario([int]$t) {
    $MarioW = $MarioFx.ActualWidth; $MarioH = $MarioFx.ActualHeight
    if ($MarioW -le 0 -or $MarioH -le 0) { return }
    $MarioGlow.Width = $MarioW
    for ($MarioN = 0; $MarioN -lt $MarioBackdropCoins.Count; $MarioN++) {
        Set-At $MarioBackdropCoins[$MarioN] ($MarioW * (0.1 + $MarioN * 0.20)) `
            (($MarioN * 59 + $MarioH - ($t * 0.12 % ($MarioH + 20))) % ($MarioH + 20) - 16)
    }

    $MarioSW = $UI.Sky.ActualWidth; $MarioSH = $UI.Sky.ActualHeight
    if ($UI.Sky.Visibility -ne 'Visible' -or $MarioSW -le 0 -or $MarioSH -le 0) { return }
    $MarioFloor = $MarioSH - 5
    foreach ($MarioC in $MarioClouds) {
        # Normalize negative remainders before shifting the cloud into view.
        $MarioCloudX = (($MarioC.fx * ($MarioSW + 24) - $t * $MarioC.v) % ($MarioSW + 24) + ($MarioSW + 24)) % ($MarioSW + 24)
        Set-At $MarioC.c ($MarioCloudX - 20) $MarioC.y
    }
    foreach ($MarioHillItem in $MarioHills) {
        $MarioHillX = (($MarioHillItem.fx * ($MarioSW + 40) - $t * 0.04) % ($MarioSW + 40) + ($MarioSW + 40)) % ($MarioSW + 40)
        Set-At $MarioHillItem.c ($MarioHillX - 24) ($MarioFloor - $MarioHillItem.h)
    }
    $MarioGround.Width = $MarioSW
    Set-At $MarioGround 0 $MarioFloor
    for ($MarioN = 0; $MarioN -lt $MarioGroundTiles.Count; $MarioN++) {
        $MarioTileX = $MarioN * 16 - ($t * 0.6 % 16)
        $MarioGroundTiles[$MarioN].Visibility = $(if ($MarioTileX -lt $MarioSW) { 'Visible' } else { 'Collapsed' })
        Set-At $MarioGroundTiles[$MarioN] $MarioTileX $MarioFloor
    }

    $MarioBlockX = [math]::Round($MarioSW * 0.57)
    $MarioPipeX = [math]::Round($MarioSW * 0.82)
    Set-At $MarioBlock $MarioBlockX ($MarioFloor - 30)
    Set-At $MarioPipe $MarioPipeX ($MarioFloor - 12)

    # Run across the row every 300 ticks, with separate parabolic jumps at the
    # question block and the pipe. No accumulating state or new WPF allocations.
    $MarioRunX = -20 + (($t % 300) / 300.0) * ($MarioSW + 40)
    $MarioBlockDistance = ($MarioRunX + 8 - ($MarioBlockX + 5)) / 21.0
    $MarioPipeDistance = ($MarioRunX + 8 - ($MarioPipeX + 7)) / 24.0
    $MarioJump = 0.0
    if ([math]::Abs($MarioBlockDistance) -lt 1) { $MarioJump = 6 * (1 - $MarioBlockDistance * $MarioBlockDistance) }
    if ([math]::Abs($MarioPipeDistance) -lt 1) { $MarioJump = [math]::Max($MarioJump, 16 * (1 - $MarioPipeDistance * $MarioPipeDistance)) }
    $MarioFrame = $(if ($MarioJump -gt 0.5) { 2 } else { [int][math]::Floor($t / 5.0) % 2 })
    for ($MarioN = 0; $MarioN -lt $MarioFrames.Count; $MarioN++) {
        $MarioFrames[$MarioN].Visibility = $(if ($MarioN -eq $MarioFrame) { 'Visible' } else { 'Collapsed' })
        Set-At $MarioFrames[$MarioN] ([math]::Round($MarioRunX)) ([math]::Round($MarioFloor - 15 - $MarioJump))
    }
    # A coin pops from the block immediately after Mario reaches its underside.
    $MarioHitPhase = ($MarioRunX + 8 - ($MarioBlockX + 5)) / 38.0
    $MarioCoinActive = $MarioHitPhase -ge 0 -and $MarioHitPhase -lt 1
    $MarioCoin.Visibility = $(if ($MarioCoinActive) { 'Visible' } else { 'Collapsed' })
    $MarioBlock.RenderTransform.Y = $(if ($MarioCoinActive) { -3 * [math]::Max(0, 1 - $MarioHitPhase * 5) } else { 0 })
    $MarioCoin.RenderTransform.ScaleX = 0.18 + 0.82 * [math]::Abs([math]::Cos($t / 3.0))
    $MarioCoin.Opacity = [math]::Max(0, [math]::Min(1, 1 - [math]::Max(0, $MarioHitPhase - 0.55) / 0.45))
    if ($MarioCoinActive) {
        Set-At $MarioCoin ($MarioBlockX + 2) ($MarioFloor - 36 - 6 * [math]::Sin([math]::PI * $MarioHitPhase))
    }
}

$Scenes.mario = @{ back = $MarioFx; sky = $MarioSky; step = ${function:Step-Mario} }
Sync-Scene
