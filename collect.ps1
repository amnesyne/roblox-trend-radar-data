# Roblox Trend Radar cloud collector: public Roblox charts as a guest, hourly history.
param([string]$Data='data/radar.json',[string]$Country='us',[string]$Device='all',[int]$Pages=2,[string]$Watch='9468765165',[int]$KeepDays=7,[int]$KeepSnaps=52,[string]$Archive='')
$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'
$UA='RobloxTrendRadar-collector/1.0'
$now=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds(); $nowMin=[int64][Math]::Floor($now/60000)
$null=Invoke-WebRequest -UseBasicParsing -Uri 'https://www.roblox.com/charts' -SessionVariable RbxWeb -UserAgent $UA
function Get-J($url){
  for($i=0;$i -lt 6;$i++){
    try{ return Invoke-RestMethod -Uri $url -WebSession $script:RbxWeb -UserAgent $UA -TimeoutSec 30 }
    catch{ $c=0; try{$c=[int]$_.Exception.Response.StatusCode}catch{}
      if($c -ge 400 -and $c -lt 500 -and $c -ne 429){ throw }
      Write-Warning "retry $i ($c): $($_.Exception.Message)"
      Start-Sleep -Seconds ([Math]::Min(60,5*($i+1)*($i+1))) }
  }
  throw "failed: $url"
}
$SID=[guid]::NewGuid().ToString(); $EX='https://apis.roblox.com/explore-api/v1/'
# previous data
$games=@{}; $snaps=New-Object System.Collections.ArrayList
if((Test-Path $Data) -and (Get-Item $Data).Length -gt 10){
  $old=Get-Content $Data -Raw -Encoding UTF8 | ConvertFrom-Json
  foreach($s in @($old.snaps)){ if($s){ [void]$snaps.Add($s) } }
  foreach($p in $old.games.PSObject.Properties){
    $g=@{}; foreach($q in $p.Value.PSObject.Properties){ if($q.Name -ne 'h'){ $g[$q.Name]=$q.Value } }
    $h=New-Object System.Collections.ArrayList; foreach($pt in @($p.Value.h)){ if($pt){ [void]$h.Add(@($pt)) } }
    $g.h=$h; $games[$p.Name]=$g
  }
}
# charts
$sorts=@(); $tok=''
for($k=0;$k -lt 20;$k++){
  $u="${EX}get-sorts?sessionId=$SID&device=$Device&country=$Country"; if($tok){ $u+='&sortsPageToken='+[uri]::EscapeDataString($tok) }
  $j=Get-J $u
  foreach($s in @($j.sorts)){ if($s -and $s.contentType -ne 'Filters' -and ($s.contentType -eq 'Games' -or $s.games)){ $sorts+=$s } }
  $tok=$j.nextSortsPageToken; if(-not $tok){ break }
}
if(-not $sorts.Count){
  foreach($id in 'top-trending','up-and-coming','top-playing-now','fun-with-friends','top-revisited','top-earning','top-rated','top-paid-access'){
    $sorts+=[pscustomobject]@{sortId=$id;sortDisplayName=$id;games=$null;nextPageToken=''}
  }
}
$snap=[ordered]@{}; $inChart=@{}
foreach($s in $sorts){
  $list=@($s.games | Where-Object {$_}); $nt=$s.nextPageToken
  if(-not $list.Count){ try{ $r=Get-J "${EX}get-sort-content?sessionId=$SID&sortId=$($s.sortId)&device=$Device&country=$Country"; $list=@($r.games); $nt=$r.nextPageToken }catch{ Write-Warning $_ } }
  for($p=1;$p -lt $Pages -and $nt;$p++){
    try{ $r=Get-J ("${EX}get-sort-content?sessionId=$SID&sortId=$($s.sortId)&device=$Device&country=$Country&pageToken="+[uri]::EscapeDataString($nt)); $list+=@($r.games); $nt=$r.nextPageToken }catch{ Write-Warning $_; break }
  }
  $ids=New-Object System.Collections.ArrayList; $pl=New-Object System.Collections.ArrayList
  foreach($g in $list){ $id=[int64]$g.universeId; if($id -and -not $ids.Contains($id)){ [void]$ids.Add($id); [void]$pl.Add([int64]$g.playerCount); $inChart["$id"]=1 } }
  if($ids.Count){ $snap[$s.sortId]=[ordered]@{name=$s.sortDisplayName;info="$($s.topicLayoutData.infoText)";ids=@($ids);p=@($pl)} }
}
Write-Output "sorts: $($snap.Count), chart games: $($inChart.Count)"
# tracked: charts + watch + young games seen in the last 7 days
$track=@{}; foreach($k in $inChart.Keys){ $track[$k]=1 }
foreach($w in ($Watch -split ',')){ if($w.Trim()){ $track[$w.Trim()]=1 } }
# starred games from the radar (watch.txt in the repo root, one universe id per line)
if(Test-Path 'watch.txt'){ $nw=0
  foreach($w in ((Get-Content 'watch.txt' -Raw) -split '[^0-9]+')){ if($w -and $w.Length -le 15 -and $nw -lt 1000){ $track[$w]=1; $nw++ } }
  Write-Output "watch.txt: $nw games" }
foreach($k in $games.Keys){ $g=$games[$k]
  $c=$null; try{ $c=[DateTimeOffset]::Parse($g.created).ToUnixTimeMilliseconds() }catch{}
  if($c -and ($now-$c) -lt 90*86400000 -and $g.ls -and ($now-[int64]$g.ls) -lt 7*86400000){ $track[$k]=1 } }
$all=@($track.Keys)
for($i=0;$i -lt $all.Count;$i+=50){
  Start-Sleep -Milliseconds 1500; $chunk=($all[$i..([Math]::Min($i+49,$all.Count-1))]) -join ','
  try{ $d=Get-J "https://games.roblox.com/v1/games?universeIds=$chunk" }catch{ Write-Warning $_; continue }
  $v=@{}; try{ foreach($x in @((Get-J "https://games.roblox.com/v1/games/votes?universeIds=$chunk").data)){ $v["$($x.id)"]=$x } }catch{ Write-Warning $_ }
  foreach($x in @($d.data)){
    if(-not $x.id){ continue }; $k="$($x.id)"
    $g=$games[$k]; if(-not $g){ $g=@{first=$now;h=(New-Object System.Collections.ArrayList)}; $games[$k]=$g }
    $g.name=$x.name; $g.placeId=$x.rootPlaceId; $g.creator=$x.creator.name; $g.creatorId=$x.creator.id; $g.creatorType=$x.creator.type
    $g.verified=[bool]$x.creator.hasVerifiedBadge; $g.created=$x.created; $g.updated=$x.updated
    $g.g1="$($x.genre_l1)"; $g.g2="$($x.genre_l2)"; $g.maxPlayers=$x.maxPlayers; $g.favs=$x.favoritedCount
    if($v[$k]){ $g.up=$v[$k].upVotes; $g.down=$v[$k].downVotes }
    if($inChart[$k]){ $g.ls=$now }
    $h=$g.h; if($h.Count -and ($nowMin-[int64]$h[$h.Count-1][0]) -lt 10){ $h.RemoveAt($h.Count-1) }
    [void]$h.Add(@($nowMin,[int64]$x.playing,[int64]$x.visits,[int64]$x.favoritedCount))
  }
}
# prune
$minKeep=$nowMin-$KeepDays*1440
foreach($k in @($games.Keys)){ $h=$games[$k].h
  while($h.Count -and [int64]$h[0][0] -lt $minKeep){ $h.RemoveAt(0) }
  if(-not $h.Count){ $games.Remove($k) } }
[void]$snaps.Add([ordered]@{t=$now;sorts=$snap})
while($snaps.Count -gt $KeepSnaps){ $snaps.RemoveAt(0) }
# archive: every finished UTC day -> <Archive>/<yyyy-MM-dd>.json.gz (written once, never changed)
function Get-Props($x){ if($x -is [System.Collections.IDictionary]){ foreach($e in $x.GetEnumerator()){ [pscustomobject]@{Name=$e.Key;Value=$e.Value} } } else { $x.PSObject.Properties } }
if($Archive){
  New-Item -ItemType Directory -Force $Archive | Out-Null
  $today=[DateTimeOffset]::FromUnixTimeMilliseconds($now).UtcDateTime.ToString('yyyy-MM-dd')
  $byDay=@{}
  foreach($s in $snaps){ $d=[DateTimeOffset]::FromUnixTimeMilliseconds([int64]$s.t).UtcDateTime.ToString('yyyy-MM-dd')
    if($d -lt $today){ if(-not $byDay[$d]){ $byDay[$d]=New-Object System.Collections.ArrayList }; [void]$byDay[$d].Add($s) } }
  foreach($d in $byDay.Keys){
    $file=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath((Join-Path $Archive "$d.json.gz"))
    if(Test-Path $file){ continue }
    $seen=@{}; $out=New-Object System.Collections.ArrayList
    foreach($s in ($byDay[$d] | Sort-Object { [int64]$_.t })){
      $so=[ordered]@{}
      foreach($pp in (Get-Props $s.sorts)){ $v=$pp.Value; $e=[ordered]@{name=$v.name;ids=@($v.ids)}; if($v.p){ $e.p=@($v.p) }; $so[$pp.Name]=$e; foreach($id in @($v.ids)){ $seen["$id"]=1 } }
      [void]$out.Add([ordered]@{t=[int64]$s.t;sorts=$so})
    }
    $gm=[ordered]@{}; foreach($id in $seen.Keys){ $gg=$games[$id]; if($gg){ $gm[$id]=@($gg.name,$gg.g1,$gg.g2,$gg.created,$gg.placeId,$gg.creator) } }
    $json=ConvertTo-Json -InputObject ([ordered]@{d=$d;dev=$Device;cc=$Country;snaps=@($out);g=$gm}) -Depth 8 -Compress
    $bytes=[Text.Encoding]::UTF8.GetBytes($json); $fs=[IO.File]::Create($file)
    $gz=New-Object IO.Compression.GZipStream($fs,[IO.Compression.CompressionLevel]::Optimal); $gz.Write($bytes,0,$bytes.Length); $gz.Close(); $fs.Close()
    Write-Output "archived $d : $($out.Count) snaps, $($bytes.Length) -> $((Get-Item $file).Length) bytes"
  }
  $dates=@(Get-ChildItem $Archive -Filter '*.json.gz' | ForEach-Object { $_.Name.Substring(0,10) } | Sort-Object)
  $idx=$ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath((Join-Path $Archive 'index.json'))
  [IO.File]::WriteAllText($idx,(ConvertTo-Json -InputObject $dates -Compress),(New-Object Text.UTF8Encoding $false))
}
# write
$sb=New-Object System.Text.StringBuilder
[void]$sb.Append('{"v":1,"t":'+$now+',"dev":"'+$Device+'","cc":"'+$Country+'","snaps":')
[void]$sb.Append((ConvertTo-Json -InputObject @($snaps) -Depth 8 -Compress))
[void]$sb.Append(',"games":{'); $first=$true
foreach($k in $games.Keys){ $g=$games[$k]; $m=[ordered]@{}
  foreach($f in 'name','placeId','creator','creatorId','creatorType','verified','created','updated','g1','g2','maxPlayers','up','down','favs','ls','first'){ if($g.ContainsKey($f)){ $m[$f]=$g[$f] } }
  $mj=ConvertTo-Json -InputObject $m -Compress
  $pts=($g.h | ForEach-Object { '['+(($_ | ForEach-Object { [string]$_ }) -join ',')+']' }) -join ','
  if(-not $first){ [void]$sb.Append(',') }; $first=$false
  [void]$sb.Append('"'+$k+'":'+$mj.Substring(0,$mj.Length-1)+',"h":['+$pts+']}')
}
[void]$sb.Append('}}')
New-Item -ItemType Directory -Force (Split-Path -Parent $Data) | Out-Null
[IO.File]::WriteAllText((Join-Path (Get-Location) $Data),$sb.ToString(),(New-Object Text.UTF8Encoding $false))
Write-Output "games: $($games.Count), snaps: $($snaps.Count), bytes: $($sb.Length)"
