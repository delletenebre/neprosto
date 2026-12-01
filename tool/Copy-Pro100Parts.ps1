# Windows PowerShell 5.1 or later, with PRO100 7.08 open on the desired model.
[CmdletBinding()]
param([string] $Destination)

$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$caption = 'PRO100 -> NeProSto'

# PRO100 writes this selection before publishing its clipboard notification.
# Watch only this session's selection and require a copy made after the prompt.
$selection = Join-Path ([IO.Path]::GetTempPath()) 'AB58759D694C45D8806CF57E258B4B1B.45BB436E26E945898D30F3FA9927A326'
$baseline = [IO.File]::GetLastWriteTimeUtc($selection)
$message = 'В PRO100 выделите нужные детали и нажмите Ctrl+C. Для всего проекта сначала нажмите Ctrl+A. Затем вернитесь в это окно и нажмите OK.'
while ($true) {
    $button = [Windows.Forms.MessageBox]::Show($message, $caption, 'OKCancel', 'Information')
    if ($button -ne 'OK') { return }
    if ([IO.File]::Exists($selection) -and [IO.File]::GetLastWriteTimeUtc($selection) -gt $baseline) {
        try {
            # An exclusive reader cannot pick up a partially written selection.
            $stream = [IO.File]::Open($selection, 'Open', 'Read', 'None')
            try {
                if ($stream.Length -lt 22 -or $stream.Length -gt 268435456) { throw 'Не удалось прочитать размер выделения.' }
                $reader = [IO.BinaryReader]::new($stream)
                $data = $reader.ReadBytes([int]$stream.Length)
            } finally { $stream.Dispose() }
            if ([Text.Encoding]::ASCII.GetString($data, 0, 4) -eq 'PSTO' -and
                [BitConverter]::ToInt32($data, 4) -eq 10 -and
                [Text.Encoding]::ASCII.GetString($data, 8, 10) -eq 'Version700' -and
                [BitConverter]::ToInt32($data, 18) -gt 0) { break }
        } catch [IO.IOException] { }
    }
    $message = 'Нет нового выделения PRO100 7.08. В нужной модели выделите детали, выберите «Правка → Копировать» и нажмите OK в этом окне.'
}

if (-not $Destination) {
    $dialog = [Windows.Forms.SaveFileDialog]::new()
    $dialog.Title = $caption
    $dialog.Filter = 'Выделение PRO100 для NeProSto (*.pro100parts)|*.pro100parts'
    $dialog.FileName = 'PRO100 parts.pro100parts'
    $dialog.AddExtension = $true
    $dialog.OverwritePrompt = $false
    try {
        do {
            if ($dialog.ShowDialog() -ne 'OK') { return }
            $Destination = $dialog.FileName
            if ([IO.File]::Exists($Destination)) {
                [void][Windows.Forms.MessageBox]::Show('Файл уже существует. Выберите имя для новой копии.', $caption)
            }
        } while ([IO.File]::Exists($Destination))
    } finally { $dialog.Dispose() }
}
# Never replace an original model or leave an incomplete exchange file.
$absolute = [IO.Path]::GetFullPath($Destination)
$temporary = Join-Path ([IO.Path]::GetDirectoryName($absolute)) ([Guid]::NewGuid().ToString() + '.tmp')
try {
    [IO.File]::WriteAllBytes($temporary, $data)
    [IO.File]::Move($temporary, $absolute)
} catch {
    [void][Windows.Forms.MessageBox]::Show($_.Exception.Message, $caption, 'OK', 'Error')
    throw
} finally {
    if ([IO.File]::Exists($temporary)) { [IO.File]::Delete($temporary) }
}
Write-Output $absolute
