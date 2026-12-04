# ------------------------------------------------------------------- sky ----
# Backdrop behind the mascot. Sky color follows the real sunrise and sunset,
# the sun and moon (in its real phase) travel an arc, stars twinkle at night.
# Weather from Open-Meteo (no key): clouds, drizzle, rain, showers, snow, fog,
# thunderstorm. Coordinates come from the config, or else once per run by IP.

$Inv = [System.Globalization.CultureInfo]::InvariantCulture

# WMO weather codes. rain/snow - how many drops or flakes at medium intensity;
# three codes in a group - light, moderate and heavy.
$WeatherKinds = @(
    @{ codes = @(0);          id = 'clear';       cover = 0.0 }
    @{ codes = @(1);          id = 'mostlyClear'; cover = 0.2 }
    @{ codes = @(2);          id = 'partly';      cover = 0.5 }
    @{ codes = @(3);          id = 'overcast';    cover = 0.85 }
    @{ codes = @(45, 48);     id = 'fog';         cover = 0.7;  fog = $true }
    @{ codes = @(51, 53, 55); id = 'drizzle';     cover = 0.8;  rain = 6 }
    @{ codes = @(56, 57);     id = 'iceDrizzle';  cover = 0.8;  rain = 6 }
    @{ codes = @(61, 63, 65); id = 'rain';        cover = 0.9;  rain = 12 }
    @{ codes = @(66, 67);     id = 'iceRain';     cover = 0.9;  rain = 12 }
    @{ codes = @(71, 73, 75); id = 'snow';        cover = 0.85; snow = 10 }
    @{ codes = @(77);         id = 'grains';      cover = 0.85; snow = 8 }
    @{ codes = @(80, 81, 82); id = 'showers';     cover = 0.85; rain = 16 }
    @{ codes = @(85, 86);     id = 'snowShowers'; cover = 0.9;  snow = 14 }
    @{ codes = @(95, 96, 99); id = 'storm';       cover = 1.0;  rain = 16; storm = $true }
)

function Get-WeatherKind([int]$code) {
    foreach ($k in $WeatherKinds) {
        $i = [array]::IndexOf($k.codes, $code)
        if ($i -lt 0) { continue }
        $mul = $(if ($k.codes.Count -eq 3) { @(0.6, 1.0, 1.35)[$i] } else { 1.0 })
        return @{
            name = T "wx.$($k.id)"; cover = $k.cover; fog = [bool]$k.fog; storm = [bool]$k.storm
            rain = [int][math]::Round([int]$k.rain * $mul); snow = [int][math]::Round([int]$k.snow * $mul)
        }
    }
    return @{ name = (T 'wx.code') -f $code; cover = 0.5; fog = $false; storm = $false; rain = 0; snow = 0 }
}

# ----- where and what weather -----

$script:Geo     = $null   # @{ lat; lon; city } from IP
$script:GeoTask = $null
$script:GeoTry  = [datetime]::MinValue
$script:Wx      = $null   # @{ code; temp; wind; sunrise; sunset; at }
$script:WxTask  = $null
$script:WxTry   = [datetime]::MinValue
$script:WxAlt   = $false  # Open-Meteo did not answer - use met.no

function Get-WeatherPlace {
    $c = $script:Cfg
    if ("$($c.weatherLat)" -ne '' -and "$($c.weatherLon)" -ne '') {
        try { return @{ lat = [double]$c.weatherLat; lon = [double]$c.weatherLon; city = $null } } catch {}
    }
    return $script:Geo
}

function Get-SunCalc([double]$lat, [double]$lon) {
    $now = Get-Date
    $gm  = 2 * [math]::PI / 365 * ($now.DayOfYear - 0.5)
    $eq  = 229.18 * (0.000075 + 0.001868 * [math]::Cos($gm) - 0.032077 * [math]::Sin($gm) -
                     0.014615 * [math]::Cos(2 * $gm) - 0.040849 * [math]::Sin(2 * $gm))
    $dec = 0.006918 - 0.399912 * [math]::Cos($gm) + 0.070257 * [math]::Sin($gm) -
           0.006758 * [math]::Cos(2 * $gm) + 0.000907 * [math]::Sin(2 * $gm) -
           0.002697 * [math]::Cos(3 * $gm) + 0.00148 * [math]::Sin(3 * $gm)
    $la  = $lat * [math]::PI / 180
    $c   = [math]::Cos(90.833 * [math]::PI / 180) / ([math]::Cos($la) * [math]::Cos($dec)) -
           [math]::Tan($la) * [math]::Tan($dec)
    # Polar day or night - the sun never sets or never rises.
    $c   = [math]::Max(-0.999, [math]::Min(0.999, $c))
    $ha  = [math]::Acos($c) * 180 / [math]::PI
    $tz  = [System.TimeZoneInfo]::Local.GetUtcOffset($now).TotalMinutes
    return @{
        sr = ((720 - 4 * ($lon + $ha) - $eq + $tz) % 1440 + 1440) % 1440
        ss = ((720 - 4 * ($lon - $ha) - $eq + $tz) % 1440 + 1440) % 1440
    }
}

# Weather to draw: from developer mode or fresh (no older than 3 hours).
function Get-SkyWeather {
    $s = $script:Sky
    if ($null -ne $s.forceWx) { return @{ code = [int]$s.forceWx; wind = 12.0 } }
    $wx = $script:Wx
    if ($wx -and ((Get-Date) - $wx.at).TotalHours -lt 3) { return $wx }
    return $null
}

function Get-SunTimes {
    if ($script:Wx -and $script:Wx.sunrise -and $script:Wx.sunset) {
        return @{ sr = $script:Wx.sunrise.TotalMinutes; ss = $script:Wx.sunset.TotalMinutes }
    }
    $place = Get-WeatherPlace
    if ($place) { return Get-SunCalc $place.lat $place.lon }
    return @{ sr = 420.0; ss = 1140.0 }
}

function Update-SkyTip {
    $parts = @()
    $wx = Get-SkyWeather
    if ($null -ne $script:Sky.forceWx -or $script:Sky.force) {
        $what = @()
        if ($script:Sky.force)           { $what += T "phase.$($script:Sky.force)" }
        if ($null -ne $script:Sky.forceWx) { $what += (Get-WeatherKind $script:Sky.forceWx).name }
        $parts += "dev · $($what -join ', ')"
    } elseif ($wx) {
        $place = Get-WeatherPlace
        $temp  = [int][math]::Round($wx.temp)
        $line  = "$(if ($temp -gt 0) { '+' })$temp°, $((Get-WeatherKind $wx.code).name)"
        if ($place -and $place.city) { $line = "$($place.city) · $line" }
        $parts += $line
        $parts += (T 'sky.wind') -f [math]::Round($wx.wind / 3.6)
    } else {
        $parts += T 'sky.noData'
    }
    $st = Get-SunTimes
    $fmt = { param($m) [timespan]::FromMinutes($m).ToString('hh\:mm') }
    $parts += (T 'sky.sun') -f (& $fmt $st.sr), (& $fmt $st.ss)
    $moon = Get-MoonInfo
    $parts += (T 'sky.moon') -f @(T 'sky.moonNames')[$moon.name], $moon.lit
    $UI.Sky.ToolTip = $parts -join "`n"
}
