param(
  [string]$DataDir = ""
)

$ErrorActionPreference = "Stop"

# Force UTF-8 without BOM for JSON-RPC over stdio
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[Console]::InputEncoding = $utf8NoBom
[Console]::OutputEncoding = $utf8NoBom

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$pluginRoot = Split-Path -Parent $scriptDir
$uiDir = Join-Path $pluginRoot "ui"
$brainDir = Join-Path $env:USERPROFILE ".gemini\antigravity\brain"

if ([string]::IsNullOrWhiteSpace($DataDir)) {
  $DataDir = Join-Path $pluginRoot "data"
}
if (-not (Test-Path $DataDir)) {
  New-Item -ItemType Directory -Force -Path $DataDir | Out-Null
}
$budgetFile = Join-Path $DataDir "budget.json"

$APP_URI = "ui://token-monitor/app.html"

function Get-DefaultBudget {
  return @{
    period = "today"
    mode = "tokens"
    limit = 5000000
    warnPercent = 75
    dangerPercent = 95
    creditRates = @{
      inputPer1M = 1.0
      cachePer1M = 0.1
      outputPer1M = 4.0
    }
  }
}

function Load-Budget {
  $def = Get-DefaultBudget
  if (Test-Path $budgetFile) {
    try {
      $raw = Get-Content -Path $budgetFile -Raw -Encoding UTF8
      $parsed = $raw | ConvertFrom-Json
      if ($parsed.period) { $def.period = [string]$parsed.period }
      if ($parsed.mode) { $def.mode = [string]$parsed.mode }
      if ($null -ne $parsed.limit -and [double]$parsed.limit -gt 0) { $def.limit = [double]$parsed.limit }
      if ($null -ne $parsed.warnPercent) { $def.warnPercent = [int]$parsed.warnPercent }
      if ($null -ne $parsed.dangerPercent) { $def.dangerPercent = [int]$parsed.dangerPercent }
      if ($parsed.creditRates) {
        if ($null -ne $parsed.creditRates.inputPer1M) { $def.creditRates.inputPer1M = [double]$parsed.creditRates.inputPer1M }
        if ($null -ne $parsed.creditRates.cachePer1M) { $def.creditRates.cachePer1M = [double]$parsed.creditRates.cachePer1M }
        if ($null -ne $parsed.creditRates.outputPer1M) { $def.creditRates.outputPer1M = [double]$parsed.creditRates.outputPer1M }
      }
    } catch {
      [Console]::Error.WriteLine("Failed to read budget.json: $_")
    }
  }
  return $def
}

function Save-Budget($argsObj) {
  $cur = Load-Budget
  if ($argsObj) {
    if ($argsObj.PSObject.Properties["period"] -and $argsObj.period) { $cur.period = [string]$argsObj.period }
    if ($argsObj.PSObject.Properties["mode"] -and $argsObj.mode) { $cur.mode = [string]$argsObj.mode }
    if ($argsObj.PSObject.Properties["limit"] -and [double]$argsObj.limit -gt 0) { $cur.limit = [double]$argsObj.limit }
    if ($argsObj.PSObject.Properties["warnPercent"]) { $cur.warnPercent = [Math]::Max(1, [Math]::Min(99, [int]$argsObj.warnPercent)) }
    if ($argsObj.PSObject.Properties["dangerPercent"]) { $cur.dangerPercent = [Math]::Max(2, [Math]::Min(100, [int]$argsObj.dangerPercent)) }
    if ($argsObj.PSObject.Properties["creditRates"] -and $argsObj.creditRates) {
      if ($null -ne $argsObj.creditRates.inputPer1M) { $cur.creditRates.inputPer1M = [double]$argsObj.creditRates.inputPer1M }
      if ($null -ne $argsObj.creditRates.cachePer1M) { $cur.creditRates.cachePer1M = [double]$argsObj.creditRates.cachePer1M }
      if ($null -ne $argsObj.creditRates.outputPer1M) { $cur.creditRates.outputPer1M = [double]$argsObj.creditRates.outputPer1M }
    }
  }
  $json = $cur | ConvertTo-Json -Depth 6
  [System.IO.File]::WriteAllText($budgetFile, $json, $utf8NoBom)
  return $cur
}

function Format-ModelName([string]$raw) {
  if ([string]::IsNullOrWhiteSpace($raw)) { return "Desconocido" }
  $parts = $raw -split '-'
  $nice = foreach ($p in $parts) {
    if ($p -eq "tiered") { continue }
    if ($p.Length -gt 0) { $p.Substring(0,1).ToUpper() + $p.Substring(1) }
  }
  return ($nice -join ' ')
}

function New-PeriodBucket {
  return @{
    inputTokens = [long]0
    cacheReadTokens = [long]0
    outputTokens = [long]0
    totalTokens = [long]0
    calls = [int]0
    convSet = @{}
    models = @{}
  }
}

function Add-ToBucket($bucket, [string]$convId, [string]$model, [long]$inTok, [long]$cacheTok, [long]$outTok) {
  $bucket.inputTokens += $inTok
  $bucket.cacheReadTokens += $cacheTok
  $bucket.outputTokens += $outTok
  $bucket.totalTokens += ($inTok + $cacheTok + $outTok)
  $bucket.calls += 1
  $bucket.convSet[$convId] = $true

  if (-not $bucket.models.ContainsKey($model)) {
    $bucket.models[$model] = @{
      model = $model
      displayName = (Format-ModelName $model)
      calls = [int]0
      inputTokens = [long]0
      cacheReadTokens = [long]0
      outputTokens = [long]0
      totalTokens = [long]0
    }
  }
  $m = $bucket.models[$model]
  $m.calls += 1
  $m.inputTokens += $inTok
  $m.cacheReadTokens += $cacheTok
  $m.outputTokens += $outTok
  $m.totalTokens += ($inTok + $cacheTok + $outTok)
}

function Compute-Credits([long]$inTok, [long]$cacheTok, [long]$outTok, $rates) {
  $c = ($inTok / 1000000.0) * $rates.inputPer1M + ($cacheTok / 1000000.0) * $rates.cachePer1M + ($outTok / 1000000.0) * $rates.outputPer1M
  return [Math]::Round($c, 4)
}

function Finalize-Bucket($bucket, $rates) {
  $modelList = New-Object System.Collections.Generic.List[object]
  foreach ($k in $bucket.models.Keys) {
    $m = $bucket.models[$k]
    $mCredits = Compute-Credits $m.inputTokens $m.cacheReadTokens $m.outputTokens $rates
    $modelList.Add(@{
      model = $m.model
      displayName = $m.displayName
      calls = $m.calls
      inputTokens = $m.inputTokens
      cacheReadTokens = $m.cacheReadTokens
      outputTokens = $m.outputTokens
      totalTokens = $m.totalTokens
      estimatedCredits = $mCredits
    })
  }
  $sortedModels = @($modelList | Sort-Object -Property @{ Expression = { $_.totalTokens }; Descending = $true })
  $credits = Compute-Credits $bucket.inputTokens $bucket.cacheReadTokens $bucket.outputTokens $rates
  return @{
    inputTokens = $bucket.inputTokens
    cacheReadTokens = $bucket.cacheReadTokens
    outputTokens = $bucket.outputTokens
    totalTokens = $bucket.totalTokens
    calls = $bucket.calls
    conversations = $bucket.convSet.Count
    estimatedCredits = $credits
    byModel = $sortedModels
  }
}

function Get-TokenStats {
  $budget = Load-Budget
  $rates = $budget.creditRates

  $now = Get-Date
  $todayStart = $now.Date
  $weekStart = $now.Date.AddDays(-6)

  $bToday = New-PeriodBucket
  $bWeek = New-PeriodBucket
  $bAll = New-PeriodBucket

  $reModel = [regex]'"model"\s*:\s*"([^"]*)"'
  $reIn = [regex]'"input_tokens"\s*:\s*(\d+)'
  $reCache = [regex]'"cache_read_tokens"\s*:\s*(\d+)'
  $reOut = [regex]'"output_tokens"\s*:\s*(\d+)'
  $reCreated = [regex]'"created_at"\s*:\s*"([^"]*)"'

  if (Test-Path $brainDir) {
    $convDirs = Get-ChildItem -Path $brainDir -Directory -ErrorAction SilentlyContinue
    foreach ($dir in $convDirs) {
      $tPath = Join-Path $dir.FullName ".system_generated\logs\transcript.jsonl"
      if (-not (Test-Path $tPath)) { continue }
      $convId = $dir.Name
      try {
        foreach ($line in [System.IO.File]::ReadLines($tPath)) {
          if (-not $line.Contains('"PLANNER_RESPONSE"')) { continue }
          $mIn = $reIn.Match($line)
          $mOut = $reOut.Match($line)
          $mCache = $reCache.Match($line)
          if (-not ($mIn.Success -or $mOut.Success -or $mCache.Success)) { continue }

          $inTok = if ($mIn.Success) { [long]$mIn.Groups[1].Value } else { 0 }
          $cacheTok = if ($mCache.Success) { [long]$mCache.Groups[1].Value } else { 0 }
          $outTok = if ($mOut.Success) { [long]$mOut.Groups[1].Value } else { 0 }
          $mMod = $reModel.Match($line)
          $model = if ($mMod.Success -and $mMod.Groups[1].Value) { $mMod.Groups[1].Value } else { "unknown" }

          Add-ToBucket $bAll $convId $model $inTok $cacheTok $outTok

          $mTs = $reCreated.Match($line)
          if ($mTs.Success) {
            try {
              $dt = [DateTimeOffset]::Parse($mTs.Groups[1].Value).LocalDateTime
              if ($dt -ge $weekStart) {
                Add-ToBucket $bWeek $convId $model $inTok $cacheTok $outTok
              }
              if ($dt -ge $todayStart) {
                Add-ToBucket $bToday $convId $model $inTok $cacheTok $outTok
              }
            } catch {}
          }
        }
      } catch {
        [Console]::Error.WriteLine("Error reading $tPath : $_")
      }
    }
  }

  return @{
    today = (Finalize-Bucket $bToday $rates)
    week = (Finalize-Bucket $bWeek $rates)
    allTime = (Finalize-Bucket $bAll $rates)
    budget = $budget
    updatedAt = $now.ToString("HH:mm:ss")
    updatedIso = $now.ToString("o")
  }
}

function Get-AppHtml {
  $htmlPath = Join-Path $uiDir "app.html"
  $sdkPath = Join-Path $uiDir "ext-apps.bundle.mjs"
  $html = [System.IO.File]::ReadAllText($htmlPath, $utf8NoBom)
  if ($html.Contains("/*__EXT_APPS_SDK__*/") -and (Test-Path $sdkPath)) {
    $sdk = [System.IO.File]::ReadAllText($sdkPath, $utf8NoBom)
    # Strip sourceMappingURL comment and turn final export{...} into a local binding object
    $sdk = [regex]::Replace($sdk, '//#\s*sourceMappingURL=.*$', '')
    $sdk = [regex]::Replace($sdk, 'export\s*\{([^}]+)\}\s*;?\s*$', {
      param($match)
      $pairs = $match.Groups[1].Value -split ',' | ForEach-Object {
        $item = $_.Trim()
        if ($item -match '^(.+?)\s+as\s+(.+)$') {
          "$($Matches[2].Trim()): $($Matches[1].Trim())"
        } elseif ($item) {
          "${item}: ${item}"
        }
      }
      "const __EXT_APPS__ = { " + ($pairs -join ', ') + " };"
    })
    $html = $html.Replace("/*__EXT_APPS_SDK__*/", $sdk)
  }
  return $html
}

function Write-JsonRpc($obj) {
  $line = $obj | ConvertTo-Json -Depth 12 -Compress
  [Console]::Out.WriteLine($line)
  [Console]::Out.Flush()
}

function Send-Result($id, $result) {
  Write-JsonRpc @{
    jsonrpc = "2.0"
    id = $id
    result = $result
  }
}

function Send-Error($id, [int]$code, [string]$message) {
  Write-JsonRpc @{
    jsonrpc = "2.0"
    id = $id
    error = @{
      code = $code
      message = $message
    }
  }
}

# Main stdio loop
while ($true) {
  $line = [Console]::In.ReadLine()
  if ($null -eq $line) { break }
  $line = $line.TrimStart([char]0xFEFF)
  if ([string]::IsNullOrWhiteSpace($line)) { continue }

  try {
    $req = $line | ConvertFrom-Json
  } catch {
    [Console]::Error.WriteLine("Invalid JSON: $_")
    continue
  }

  $method = [string]$req.method
  $hasId = $null -ne $req.PSObject.Properties["id"]
  $id = if ($hasId) { $req.id } else { $null }

  if (-not $hasId) {
    # Notification (e.g. notifications/initialized, notifications/cancelled) - do not reply
    continue
  }

  try {
    switch ($method) {
      "initialize" {
        $proto = "2025-03-26"
        if ($req.params -and $req.params.protocolVersion) {
          $proto = [string]$req.params.protocolVersion
        }
        Send-Result $id @{
          protocolVersion = $proto
          capabilities = @{
            tools = @{}
            resources = @{}
          }
          serverInfo = @{
            name = "token-monitor"
            version = "1.0.0"
          }
        }
      }
      "ping" {
        Send-Result $id @{}
      }
      "tools/list" {
        $tools = @(
          @{
            name = "open_token_monitor"
            title = "Token Monitor"
            description = "Abre el visor compacto de consumo de tokens y presupuesto de créditos en el panel lateral."
            inputSchema = @{
              type = "object"
              properties = @{}
            }
            _meta = @{
              ui = @{
                resourceUri = $APP_URI
              }
              "com.google.antigravity/ui" = @{
                entrypoints = @(
                  @{
                    type = "aux_pane"
                    title = "Token Monitor"
                  }
                )
              }
            }
          },
          @{
            name = "get_token_stats"
            title = "Obtener estadísticas de tokens"
            description = "Lee las métricas actuales de consumo de tokens desde los transcripts locales."
            inputSchema = @{
              type = "object"
              properties = @{}
            }
            _meta = @{
              ui = @{
                visibility = @("app")
              }
            }
          },
          @{
            name = "save_budget_config"
            title = "Guardar configuración de presupuesto"
            description = "Persiste los límites y alertas de presupuesto de tokens/créditos."
            inputSchema = @{
              type = "object"
              properties = @{
                period = @{ type = "string" }
                mode = @{ type = "string" }
                limit = @{ type = "number" }
                warnPercent = @{ type = "number" }
                dangerPercent = @{ type = "number" }
                creditRates = @{
                  type = "object"
                  properties = @{
                    inputPer1M = @{ type = "number" }
                    cachePer1M = @{ type = "number" }
                    outputPer1M = @{ type = "number" }
                  }
                }
              }
            }
            _meta = @{
              ui = @{
                visibility = @("app")
              }
            }
          }
        )
        Send-Result $id @{ tools = $tools }
      }
      "resources/list" {
        $resources = @(
          @{
            uri = $APP_URI
            name = "Token Monitor"
            description = "Interfaz gráfica compacta para monitoreo de tokens y presupuesto."
            mimeType = "text/html;profile=mcp-app"
            _meta = @{
              ui = @{
                prefersBorder = $false
              }
            }
          }
        )
        Send-Result $id @{ resources = $resources }
      }
      "resources/read" {
        $uri = [string]$req.params.uri
        if ($uri -ne $APP_URI) {
          Send-Error $id -32602 "Unknown resource URI: $uri"
          break
        }
        $html = Get-AppHtml
        Send-Result $id @{
          contents = @(
            @{
              uri = $APP_URI
              mimeType = "text/html;profile=mcp-app"
              text = $html
            }
          )
        }
      }
      "tools/call" {
        $toolName = [string]$req.params.name
        $toolArgs = $req.params.arguments
        switch ($toolName) {
          "open_token_monitor" {
            $stats = Get-TokenStats
            $summary = "Token Monitor: Hoy $($stats.today.totalTokens) tokens ($($stats.today.calls) turnos) | Semana $($stats.week.totalTokens) tokens | Total $($stats.allTime.totalTokens) tokens."
            Send-Result $id @{
              content = @(@{ type = "text"; text = $summary })
              structuredContent = $stats
            }
          }
          "get_token_stats" {
            $stats = Get-TokenStats
            Send-Result $id @{
              content = @(@{ type = "text"; text = "OK" })
              structuredContent = $stats
            }
          }
          "save_budget_config" {
            $saved = Save-Budget $toolArgs
            $stats = Get-TokenStats
            Send-Result $id @{
              content = @(@{ type = "text"; text = "Configuración guardada." })
              structuredContent = $stats
            }
          }
          default {
            Send-Error $id -32602 "Unknown tool: $toolName"
          }
        }
      }
      default {
        Send-Error $id -32601 "Method not found: $method"
      }
    }
  } catch {
    [Console]::Error.WriteLine("Handler error for ${method}: $_")
    Send-Error $id -32603 $_.Exception.Message
  }
}
