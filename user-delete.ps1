# Manutencao dos computadores escolares
# ATENCAO: sem parametros, APAGA DE VERDADE.
# Com -Simular: so mostra o que faria.
#Requires -RunAsAdministrator
param([switch]$Simular, [switch]$Executar)
# -Simular sempre prevalece
$Executar = -not $Simular

$Manter = @('Administrador','Suporte','Instrutor')
# Excluidos alem dos usuarios com nome de CPF
$ExcluirTambem = @('Aluno')
# Nomes que sao um CPF (com ou sem pontuacao) sao excluidos
$PadraoCPF = '^(\d{11}|\d{3}\.\d{3}\.\d{3}-\d{2})$'

$PastaLog = "$env:ProgramData\ManutencaoEscola"
New-Item -ItemType Directory -Path $PastaLog -Force | Out-Null
Start-Transcript -Path (Join-Path $PastaLog ("log_{0:yyyy-MM-dd_HHmmss}.txt" -f (Get-Date))) | Out-Null

# Apaga um item sem seguir atalhos de pasta (junctions / links)
function Remove-Item-Seguro($item) {
    try {
        $link = $item.Attributes -band [IO.FileAttributes]::ReparsePoint
        if ($item.PSIsContainer -and -not $link) {
            Get-ChildItem -LiteralPath $item.FullName -Force -ErrorAction SilentlyContinue |
                ForEach-Object { Remove-Item-Seguro $_ }
        }
        $item.Attributes = $item.Attributes -band (-bnot [IO.FileAttributes]::ReadOnly)
        $item.Delete()
    } catch {}   # arquivo em uso ou protegido
}

# Esvazia uma pasta (mantem a pasta) ou apaga um arquivo
function Limpar($caminho) {
    if (-not (Test-Path -LiteralPath $caminho)) { return }
    if (-not $Executar) { Write-Host "[SIMULACAO] Limparia: $caminho"; return }
    $item = Get-Item -LiteralPath $caminho -Force
    if ($item.PSIsContainer -and -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        Get-ChildItem -LiteralPath $caminho -Force -ErrorAction SilentlyContinue |
            ForEach-Object { Remove-Item-Seguro $_ }
    } else {
        Remove-Item-Seguro $item
    }
}

function Remove-UsuariosCPF {
    Write-Host "`n== Excluindo alunos =="
    $perfis = Get-CimInstance Win32_UserProfile | Where-Object { -not $_.Special }
    $sidsComPerfilRestante = @()

    foreach ($perfil in $perfis) {
        try {
            $conta = (New-Object Security.Principal.SecurityIdentifier($perfil.SID)).
                Translate([Security.Principal.NTAccount]).Value
            $nome = $conta.Split('\')[-1]
        } catch {
            # Conta ja nao existe: usa o nome da pasta (ex.: 12345678901.PC01)
            $nome = (Split-Path $perfil.LocalPath -Leaf) -replace '^(\d{11})\..+$','$1'
        }

        if ($nome -in $Manter -or $perfil.SID -match '-500$' -or ($nome -notmatch $PadraoCPF -and $nome -notin $ExcluirTambem)) {
            Write-Host "Mantido: $nome"
            continue
        }
        if ($perfil.Loaded) {
            Write-Warning "$nome esta conectado. Ficara para a proxima execucao."
            $sidsComPerfilRestante += $perfil.SID
            continue
        }
        if (-not $Executar) { Write-Host "[SIMULACAO] Excluiria o perfil: $nome ($($perfil.LocalPath))"; continue }

        try {
            $perfil | Remove-CimInstance -ErrorAction Stop
            Limpar "C:\`$Recycle.Bin\$($perfil.SID)"
            Write-Host "Perfil excluido: $nome"
        } catch {
            Write-Warning "Falha ao excluir o perfil de ${nome}: $_"
            $sidsComPerfilRestante += $perfil.SID
        }
    }

    # Contas locais (inclusive as que nunca fizeram logon)
    Get-LocalUser | Where-Object {
        ($_.Name -match $PadraoCPF -or $_.Name -in $ExcluirTambem) -and $_.Name -notin $Manter -and
        $_.SID.Value -notmatch '-500$' -and $_.SID.Value -notin $sidsComPerfilRestante
    } | ForEach-Object {
        if (-not $Executar) { Write-Host "[SIMULACAO] Excluiria a conta: $($_.Name)"; return }
        try {
            Remove-LocalUser -SID $_.SID -ErrorAction Stop
            Write-Host "Conta excluida: $($_.Name)"
        } catch { Write-Warning "Falha ao excluir a conta $($_.Name): $_" }
    }
}

# Somente cache: nao apaga cookies, senhas nem dados de login
function Limpar-Caches {
    Write-Host "`n== Limpando caches =="
    foreach ($u in $Manter) {
        $local = "C:\Users\$u\AppData\Local"
        foreach ($nav in @('Google\Chrome','Microsoft\Edge')) {
            Get-ChildItem -LiteralPath "$local\$nav\User Data" -Directory -ErrorAction SilentlyContinue |
                ForEach-Object {
                    foreach ($c in @('Cache','Code Cache','GPUCache','Service Worker\CacheStorage','DawnCache')) {
                        Limpar (Join-Path $_.FullName $c)
                    }
                }
        }
        Get-ChildItem -LiteralPath "$local\Mozilla\Firefox\Profiles" -Directory -ErrorAction SilentlyContinue |
            ForEach-Object { Limpar (Join-Path $_.FullName 'cache2') }
        Limpar "$local\Temp"
        Limpar "$local\Google\Chrome\User Data\OptGuideOnDeviceModel"
        Limpar "$local\Packages\MSTeams_8wekyb3d8bbwe\LocalCache\Microsoft\MSTeams"
    }
    Limpar "$env:SystemRoot\Temp"
}

function Mostrar-Espaco {
    $d = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'"
    Write-Host ("Livre em C: {0:N1} GB" -f ($d.FreeSpace / 1GB))
}

$inicio = Get-Date
if (-not $Executar) { Write-Warning "MODO SIMULACAO: nada sera apagado." }
Mostrar-Espaco
if ($Executar) {
    Get-Process chrome, msedge, firefox, Teams, ms-teams -ErrorAction SilentlyContinue |
        Stop-Process -Force -ErrorAction SilentlyContinue
}
Remove-UsuariosCPF
Limpar-Caches
Mostrar-Espaco
Write-Host "Concluido em $((Get-Date) - $inicio)"
Stop-Transcript | Out-Null
