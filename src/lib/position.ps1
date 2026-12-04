function Save-Position {
    if ($script:Preview -or $win.WindowState -ne 'Normal') { return }
    $script:Cfg.left=$win.Left; $script:Cfg.top=$win.Top
    Save-Config $script:Cfg
}
function Restore-Position {
    if ($script:Preview) { $win.WindowStartupLocation='CenterScreen'; return }
    if ($null -eq $script:Cfg.left -or $null -eq $script:Cfg.top) { return }
    try {
        $left=[double]$script:Cfg.left; $top=[double]$script:Cfg.top
        if ([double]::IsNaN($left) -or [double]::IsNaN($top) -or [double]::IsInfinity($left) -or [double]::IsInfinity($top)) { throw 'Invalid position' }
        $transform=[Windows.PresentationSource]::FromVisual($win).CompositionTarget.TransformFromDevice
        $header=[Windows.Rect]::new($left,$top,160,32)
        foreach ($screen in [Windows.Forms.Screen]::AllScreens) {
            $a=$screen.WorkingArea
            $origin=$transform.Transform([Windows.Point]::new($a.Left,$a.Top))
            $end=$transform.Transform([Windows.Point]::new($a.Right,$a.Bottom))
            $visible=[Windows.Rect]::Intersect($header,[Windows.Rect]::new($origin,$end))
            if (-not $visible.IsEmpty -and $visible.Width -ge 64 -and $visible.Height -ge 24) { $win.Left=$left; $win.Top=$top; return }
        }
    } catch {}
    $win.Left=[Windows.SystemParameters]::WorkArea.Left+30
    $win.Top=[Windows.SystemParameters]::WorkArea.Top+30
}
