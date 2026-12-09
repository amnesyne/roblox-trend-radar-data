# Roblox Trend Radar: catalog of US Roblox games found through Roblox search (guest session, US runner).
# Each run searches the next slice of keywords (whole list every few hours), refreshes the details of the
# least recently refreshed games, and writes data/catalog.json.gz plus data/hot.txt (young rising games
# the hourly collector should track with full history).
param([string]$Out='data/catalog.json.gz',[string]$Hot='data/hot.txt',[int]$PageBudget=450,[int]$Depth=20,[int]$RefreshCalls=80,[int]$MaxGames=40000,[int]$DetailSec=420,[int]$HotN=300)
$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'
$UA='RobloxTrendRadar-collector/1.0'
$now=[DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds(); $nowMin=[int64][Math]::Floor($now/60000)
$null=Invoke-WebRequest -UseBasicParsing -Uri 'https://www.roblox.com/charts' -SessionVariable RbxWeb -UserAgent $UA
function Get-J($url){
  for($i=0;$i -lt 5;$i++){
    try{ return Invoke-RestMethod -Uri $url -WebSession $script:RbxWeb -UserAgent $UA -TimeoutSec 30 }
    catch{ $c=0; try{$c=[int]$_.Exception.Response.StatusCode}catch{}
      if($c -ge 400 -and $c -lt 500 -and $c -ne 429){ throw }
      Write-Warning "retry $i ($c): $($_.Exception.Message)"
      Start-Sleep -Seconds ([Math]::Min(60,5*($i+1)*($i+1))) }
  }
  throw "failed: $url"
}
function Fmt-T($v){ if($null -eq $v -or "$v" -eq ''){ return $null }; if($v -is [datetime]){ return $v.ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ss')+'Z' }; $t="$v"; return $t.Substring(0,[Math]::Min(19,$t.Length))+'Z' }
$KW=@('simulator','tycoon','obby','tower defense','rng','incremental','idle','clicker','anime','horror','survival','roleplay','rp','story',
'escape','parkour','racing','car','driving','fishing','farming','pet','pets','hatch','egg','mining','digging','cooking','restaurant','cafe',
'shop','store','school','hospital','police','prison','military','war','shooter','fps','gun','pvp','battle','battlegrounds','fighting',
'sword','boxing','ninja','magic','wizard','dragon','monster','zombie','apocalypse','survive','disaster','tsunami','tornado','lava',
'hide and seek','tag','murder mystery','detective','impostor','party','minigames','trivia','quiz','guess','draw','art','music','dance',
'rhythm','fashion','dress up','makeover','hair','beauty','house','home','build','building','sandbox','craft','block','tower','climb',
'jump','stairs','speed','run','runner','walk','slide','ragdoll','physics','destroy','destruction','smash','crash','train','plane','boat',
'rocket','space','planet','alien','ocean','shark','island','jungle','forest','dinosaur','animal','cat','dog','horse','bird','bee','bug',
'slime','brainrot','skibidi','meme','noob','admin','troll','button','door','doors','backrooms','liminal','scary','chase','hunt','hunter',
'bow','golf','soccer','football','basketball','baseball','volleyball','hockey','bowling','skate','bike','dodgeball','sports','gym',
'strength','muscle','punch','superhero','hero','villain','powers','ability','elemental','fire','ice','merge','upgrade','rebirth','tap',
'grow','garden','plant','tree','fruit','food','eat','giant','tiny','evolve','evolution','mutation','steal','rob','heist','bank','money',
'rich','business','factory','conveyor','mine','ore','gem','crystal','treasure','gold','loot','chest','dungeon','rpg','quest','adventure',
'open world','life','city','town','neighborhood','family','baby','camp','christmas','winter','snow','santa','gift','halloween','pumpkin',
'ghost','vampire','werewolf','witch','robot','mech','tank','helicopter','jet','drone','car crash','truck','bus','taxi','delivery','pizza',
'burger','candy','cake','ice cream','sushi','farm','cow','chicken','fish','aquarium','zoo','park','theme park','roller coaster','water park',
'pool','beach','summer','vacation','hotel','airport','cruise','pirate','knight','castle','kingdom','king','queen','princess','royal',
'medieval','viking','samurai','spartan','gladiator','arena','tournament','duel','1v1','team','squad','clan','co-op','teamwork','friends',
'2 player','solo','challenge','hard','impossible','difficulty chart','troll obby','tower of','obstacle','maze','puzzle','escape room',
'logic','math','memory','color','find','find the','hidden','collect','badge','badges','secret','mystery','cards','card','deck','gacha',
'roll','luck','lucky','slots','spin','wheel','casino','trade','trading','market','sell','buy','auction','stocks','crypto','miner',
'blox','obbies','simulator 2','tycoon 2','new','update','beta','alpha','classic','retro','old','2025','2026','fast','slow','fat',
'strong','smart','long','tall','big','small','sus','funny','cute','kawaii','chill','relax','cozy','hangout','vibe','social','chat',
'voice','dating','wedding','school life','high school','college','job','work','career','doctor','firefighter','chef','pilot','spy',
'agent','ninja tycoon','army tycoon','superhero tycoon','pet simulator','anime fighting','tower defense simulator','rng game','sols',
'blade','katana','spear','axe','hammer','shield','armor','gear','weapon','weapons','bomb','explosion','nuke','meteor','asteroid','sun',
'moon','star','galaxy','universe','dimension','portal','time','clock','day','night','dream','nightmare','creepy','killer','escape the killer',
'chased','monster hunt','boss','boss fight','raid','wave','waves','defense','base','base defense','fort','fortress','siege','strategy','rts',
'tactics','simulator game','incremental game','idle game','grind','afk','afk farm','auto','autoclick','satisfying','asmr','oddly satisfying')
$KW=@($KW | Select-Object -Unique)
# previous catalog
$G=@{}; $kwi=0; $minOn=0
if((Test-Path $Out) -and (Get-Item $Out).Length -gt 20){
  try{
    $fs=[IO.File]::OpenRead((Resolve-Path $Out)); $gz=New-Object IO.Compression.GZipStream($fs,[IO.Compression.CompressionMode]::Decompress)
    $sr=New-Object IO.StreamReader($gz,[Text.Encoding]::UTF8); $txt=$sr.ReadToEnd(); $sr.Close()
    $old=$txt | ConvertFrom-Json; $kwi=[int]$old.kwi; $minOn=[int64]$old.minOn
    foreach($p in $old.games.PSObject.Properties){ $e=@{}; foreach($q in $p.Value.PSObject.Properties){ $e[$q.Name]=$q.Value }
      $h=New-Object System.Collections.ArrayList; foreach($pt in @($e.h)){ if($pt){ [void]$h.Add(@([int64]$pt[0],[int64]$pt[1])) } }; $e.h=$h; $e.cr=Fmt-T $e.cr; $e.up=Fmt-T $e.up
      $G[$p.Name]=$e }
  }catch{ Write-Warning "old catalog unreadable: $_" }
}
Write-Output "catalog before: $($G.Count) games, keyword cursor $kwi / $($KW.Count)"
function Add-Point($e,[int64]$on){
  $h=$e.h; if($h.Count -and ($nowMin-[int64]$h[$h.Count-1][0]) -lt 50){ $h.RemoveAt($h.Count-1) }
  [void]$h.Add(@($nowMin,$on)); while($h.Count -and ($nowMin-[int64]$h[0][0]) -gt 2880){ $h.RemoveAt(0) }
  while($h.Count -gt 16){ $h.RemoveAt(0) }
  $e.o=$on; $e.ot=$nowMin
}
function Get-E($id,[int64]$on){ $k="$id"; $e=$G[$k]; if(-not $e){ if($on -lt $script:minOn){ return $null }; $e=@{fs=$nowMin;h=(New-Object System.Collections.ArrayList)}; $G[$k]=$e; $script:newN++ }; return $e }
# 1) search the next slice of keywords
$pages=0; $kwDone=0; $newN=0; $seen=@{}
if($kwi -ge $KW.Count){ $kwi=0 }
while($pages -lt $PageBudget -and $kwDone -lt $KW.Count){
  $word=$KW[$kwi]; $sid=[guid]::NewGuid().ToString(); $tok=''; $dry=0
  for($p=0;$p -lt $Depth -and $pages -lt $PageBudget;$p++){
    $u="https://apis.roblox.com/search-api/omni-search?searchQuery=$([uri]::EscapeDataString($word))&sessionId=$sid&pageType=all"
    if($tok){ $u+='&pageToken='+[uri]::EscapeDataString($tok) }
    try{ $j=Get-J $u }catch{ Write-Warning "search '$word': $_"; break }
    $pages++; $live=0
    foreach($grp in @($j.searchResults)){ if($grp.contentGroupType -ne 'Game'){ continue }
      foreach($c in @($grp.contents)){ $id=[int64]$c.universeId; if(-not $id -or $c.isSponsored){ continue }
        $e=Get-E $id ([int64]$c.playerCount); if(-not $e){ continue }; $e.n="$($c.name)".Trim(); $e.p=[int64]$c.rootPlaceId; $e.u=[int64]$c.totalUpVotes; $e.d=[int64]$c.totalDownVotes
        if($c.creatorHasVerifiedBadge){ $e.v=1 }; $e.s=$nowMin; $seen["$id"]=1
        Add-Point $e ([int64]$c.playerCount); if([int64]$c.playerCount -ge 5){ $live++ } } }
    $tok=$j.nextPageToken; if(-not $tok){ break }
    if($live -eq 0){ $dry++; if($dry -ge 2){ break } } else { $dry=0 }
    Start-Sleep -Milliseconds 120
  }
  $kwi=($kwi+1) % $KW.Count; $kwDone++
}
Write-Output "search: $kwDone keywords, $pages pages, $($seen.Count) games seen, $newN new"
# 2) details (creator, dates, genre, visits) for new games, then for the least recently refreshed
$need=@($G.Keys | Where-Object { -not $G[$_].dt } | Sort-Object { -[int64]$G[$_].o })
$stale=@($G.Keys | Where-Object { $G[$_].dt } | Sort-Object { [int64]$G[$_].dt })
$queue=@($need)+@($stale); $calls=0; $dsw=[Diagnostics.Stopwatch]::StartNew()
for($i=0;$i -lt $queue.Count -and $calls -lt $RefreshCalls -and $dsw.Elapsed.TotalSeconds -lt $DetailSec;$i+=50){
  $chunk=($queue[$i..([Math]::Min($i+49,$queue.Count-1))]) -join ','; $calls++
  try{ $d=Get-J "https://games.roblox.com/v1/games?universeIds=$chunk" }catch{ Write-Warning $_; Start-Sleep -Seconds 2; continue }
  $got=@{}
  foreach($x in @($d.data)){ if(-not $x.id){ continue }; $e=$G["$($x.id)"]; if(-not $e){ continue }; $got["$($x.id)"]=1
    $e.n="$($x.name)".Trim(); $e.p=[int64]$x.rootPlaceId; $e.c="$($x.creator.name)"; $e.ci=[int64]$x.creator.id; $e.ct="$($x.creator.type)"
    if($x.creator.hasVerifiedBadge){ $e.v=1 } else { $e.Remove('v') }
    $e.cr=Fmt-T $x.created; $e.up=Fmt-T $x.updated
    $e.g1="$($x.genre_l1)"; $e.g2="$($x.genre_l2)"; $e.vi=[int64]$x.visits; $e.f=[int64]$x.favoritedCount; $e.mp=[int]$x.maxPlayers
    $e.dt=$nowMin; Add-Point $e ([int64]$x.playing) }
  foreach($k in ($chunk -split ',')){ if(-not $got[$k] -and $G[$k]){ $G[$k].dt=$nowMin; $G[$k].gone=1 } }
  Start-Sleep -Milliseconds 1500
}
Write-Output "details: $calls calls ($($need.Count) were new)"
# 3) prune: deleted/private games, games nobody played for a day, games not seen for 14 days, overflow (lowest online first; later finds below that level are skipped)
foreach($k in @($G.Keys)){ $e=$G[$k]; $mx=0; foreach($pt in $e.h){ if([int64]$pt[1] -gt $mx){ $mx=[int64]$pt[1] } }
  if($e.gone -or (-not $e.n) -or ($mx -eq 0 -and ($nowMin-[int64]$e.fs) -gt 1440) -or ($e.ot -and ($nowMin-[int64]$e.ot) -gt 20160)){ $G.Remove($k) } }
if($G.Count -gt $MaxGames){ $drop=@($G.Keys | Sort-Object { [int64]$G[$_].o } | Select-Object -First ($G.Count-$MaxGames)); foreach($k in $drop){ $G.Remove($k) }; $minOn=[int64]$G[@($G.Keys | Sort-Object { [int64]$G[$_].o } | Select-Object -First 1)[0]].o } else { $minOn=0 }
# 4) young rising games for the hourly collector (full history there)
$hotIds=@($G.Keys | Where-Object { $e=$G[$_]; $c=$null; try{ $c=[DateTimeOffset]::Parse($e.cr,[Globalization.CultureInfo]::InvariantCulture).ToUnixTimeMilliseconds() }catch{}
  $c -and ($now-$c) -lt 60*86400000 -and [int64]$e.o -ge 300 } | Sort-Object { -[int64]$G[$_].o } | Select-Object -First $HotN)
New-Item -ItemType Directory -Force (Split-Path -Parent $Hot) | Out-Null
[IO.File]::WriteAllText((Join-Path (Get-Location) $Hot),($hotIds -join ','),(New-Object Text.UTF8Encoding $false))
# 5) write
$sb=New-Object System.Text.StringBuilder
[void]$sb.Append('{"v":1,"t":'+$now+',"cc":"us","kwi":'+$kwi+',"kwN":'+$KW.Count+',"minOn":'+$minOn+',"games":{'); $first=$true
foreach($k in $G.Keys){ $e=$G[$k]; $m=[ordered]@{}
  foreach($f in 'n','p','c','ci','ct','v','cr','up','g1','g2','vi','f','u','d','mp','o','ot','fs','dt','s'){ if($e.ContainsKey($f) -and $null -ne $e[$f] -and "$($e[$f])" -ne ''){ $m[$f]=$e[$f] } }
  $mj=ConvertTo-Json -InputObject $m -Compress
  $pts=($e.h | ForEach-Object { '['+$_[0]+','+$_[1]+']' }) -join ','
  if(-not $first){ [void]$sb.Append(',') }; $first=$false
  [void]$sb.Append('"'+$k+'":'+$mj.Substring(0,$mj.Length-1)+',"h":['+$pts+']}')
}
[void]$sb.Append('}}')
New-Item -ItemType Directory -Force (Split-Path -Parent $Out) | Out-Null
$bytes=[Text.Encoding]::UTF8.GetBytes($sb.ToString()); $file=Join-Path (Get-Location) $Out; $fs=[IO.File]::Create($file)
$gz=New-Object IO.Compression.GZipStream($fs,[IO.Compression.CompressionLevel]::Optimal); $gz.Write($bytes,0,$bytes.Length); $gz.Close(); $fs.Close()
Write-Output "catalog: $($G.Count) games, hot: $($hotIds.Count), json $($bytes.Length) -> gz $((Get-Item $file).Length) bytes"
