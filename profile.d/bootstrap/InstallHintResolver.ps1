# ===============================================
# InstallHintResolver.ps1
# Preference-aware install hint resolution
# ===============================================
# Depends on: MissingToolWarnings.ps1 (platform utilities),
#             ToolInstallRegistry.ps1 (Get-ToolInstallMethodRegistry,
#             Get-ToolSpecificInstallMethod, Get-InstallMethodFallbackChain,
#             Test-CommandAvailable)
# ===============================================

<#
.SYNOPSIS
    Preference-aware install hint resolution for missing tool warnings.

.DESCRIPTION
    Provides Get-PreferenceAwareInstallHint, which generates install hint strings
    that respect user-configured package manager preferences via environment variables
    (PS_PYTHON_PACKAGE_MANAGER, PS_NODE_PACKAGE_MANAGER, PS_PYTHON_RUNTIME, etc.).
    Falls back to sensible platform defaults when preferences are not set.
    Depends on ToolInstallRegistry.ps1 for registry data and fallback chains.

.NOTES
    Load after ToolInstallRegistry.ps1.
#>

<#
.SYNOPSIS
    Gets a preference-aware install hint for a tool.

.DESCRIPTION
    Generates an install hint string that respects user preferences for:
    - Python package managers (PS_PYTHON_PACKAGE_MANAGER)
    - Node.js package managers (PS_NODE_PACKAGE_MANAGER)
    - Python runtime (PS_PYTHON_RUNTIME)
    - Rust package managers (PS_RUST_PACKAGE_MANAGER)
    - Go package managers (PS_GO_PACKAGE_MANAGER)
    - Java build tools (PS_JAVA_BUILD_TOOL)
    - Ruby package managers (PS_RUBY_PACKAGE_MANAGER)
    - PHP package managers (PS_PHP_PACKAGE_MANAGER)
    - .NET package managers (PS_DOTNET_PACKAGE_MANAGER)
    - Dart package managers (PS_DART_PACKAGE_MANAGER)
    - Elixir package managers (PS_ELIXIR_PACKAGE_MANAGER)
    
    Falls back to sensible defaults if preferences are not set or tools are not available.

.PARAMETER ToolName
    Name of the tool to get install hint for.

.PARAMETER ToolType
    Type of tool: 'python-package', 'node-package', 'python-runtime', 'rust-package', 
    'go-package', 'java-build-tool', 'ruby-package', 'php-package', 'dotnet-package', 
    'dart-package', 'elixir-package', or 'generic'.
    If not specified, attempts to auto-detect based on tool name.

.PARAMETER DefaultInstallCommand
    Default install command to use if preference detection fails.
    For Python packages, should include {package} placeholder.
    For Node packages, should include {package} placeholder.

.OUTPUTS
    System.String
    Formatted install hint (e.g., "Install with: uv tool install pipenv").

.EXAMPLE
    $hint = Get-PreferenceAwareInstallHint -ToolName 'pipenv' -ToolType 'python-package'
    Write-MissingToolWarning -Tool 'pipenv' -InstallHint $hint
    
    Gets install hint for pipenv using preferred Python package manager.

.EXAMPLE
    $hint = Get-PreferenceAwareInstallHint -ToolName 'typescript' -ToolType 'node-package'
    Write-MissingToolWarning -Tool 'typescript' -InstallHint $hint
    
    Gets install hint for typescript using preferred Node package manager.
#>
function global:Get-PreferenceAwareInstallHint {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$ToolName,
        
        [ValidateSet('python-package', 'node-package', 'python-runtime', 'rust-package', 'go-package', 'java-build-tool', 'ruby-package', 'php-package', 'dotnet-package', 'dart-package', 'elixir-package', 'generic')]
        [string]$ToolType = 'generic',
        
        [string]$DefaultInstallCommand
    )
    
    # Check tool-specific installation method registry first
    # If found, generate a fallback chain from all available methods
    $packageName = if (Get-Command Resolve-InstallPackageName -ErrorAction SilentlyContinue) {
        Resolve-InstallPackageName -ToolName $ToolName
    }
    else {
        $ToolName
    }
    $toolSpecificMethod = Get-ToolSpecificInstallMethod -ToolName $packageName
    if ($toolSpecificMethod) {
        # Get all available methods for this tool to build a fallback chain
        $registry = Get-ToolInstallMethodRegistry
        $toolLower = $packageName.ToLower()
        
        if ($registry.ContainsKey($toolLower)) {
            $toolMethods = $registry[$toolLower]
            
            # Detect platform
            $platform = if (Get-Command Get-Platform -ErrorAction SilentlyContinue) {
                try { (Get-Platform).Name } catch { 'Windows' }
            }
            else {
                if ($IsWindows -or $PSVersionTable.PSVersion.Major -lt 6) { 'Windows' }
                elseif ($IsLinux) { 'Linux' }
                elseif ($IsMacOS) { 'macOS' }
                else { 'Windows' }
            }
            
            if ($toolMethods.ContainsKey($Platform)) {
                $platformMethods = $toolMethods[$Platform]
                $availableMethods = @()
                
                # Collect all available methods for this platform
                foreach ($methodName in $platformMethods.Keys) {
                    $method = $platformMethods[$methodName]
                    if ($methodName -eq 'curl' -or $methodName -eq 'powershell' -or (Test-CommandAvailable -CommandName $methodName)) {
                        # For powershell, verify we're on Windows
                        if ($methodName -eq 'powershell' -and $Platform -ne 'Windows' -and -not ($IsWindows -or $PSVersionTable.PSVersion.Major -lt 6)) {
                            continue
                        }
                        $availableMethods += $method
                    }
                }
                
                # Use preference to determine preferred method
                $systemPm = if ($env:PS_SYSTEM_PACKAGE_MANAGER) { $env:PS_SYSTEM_PACKAGE_MANAGER.ToLower() } else { 'auto' }
                $preferredMethod = $toolSpecificMethod
                
                # If a preferred system package manager is set and available, prioritize it
                if ($systemPm -ne 'auto' -and $platformMethods.ContainsKey($systemPm)) {
                    $preferredMethodFromRegistry = $platformMethods[$systemPm]
                    if (Test-CommandAvailable -CommandName $systemPm) {
                        $preferredMethod = $preferredMethodFromRegistry
                    }
                }
                
                # Generate fallback chain with preferred method first
                $fallbackChain = Get-InstallMethodFallbackChain -PreferredMethod $preferredMethod -FallbackMethods $availableMethods -MaxFallbacks 3
                
                if ($fallbackChain) {
                    return "Install with: $fallbackChain"
                }
            }
        }
        
        # Fallback: just return the single method
        return "Install with: $toolSpecificMethod"
    }
    
    # Auto-detect tool type if not specified
    if ($ToolType -eq 'generic') {
        # Common Python package managers
        $pythonManagers = @('pipenv', 'poetry', 'hatch', 'pdm', 'rye', 'uv', 'pip', 'conda')
        # Common Node package managers
        $nodeManagers = @('npm', 'pnpm', 'yarn', 'bun')
        # Python runtime tools
        $pythonRuntimes = @('python', 'python3', 'py')
        # Rust tools
        $rustTools = @('cargo', 'rustup', 'rustc', 'cargo-binstall', 'cargo-watch', 'cargo-audit', 'cargo-outdated')
        # Go tools
        $goTools = @('go', 'goreleaser', 'mage', 'golangci-lint')
        # Java build tools
        $javaTools = @('mvn', 'maven', 'gradle', 'ant', 'sbt', 'kotlinc', 'scalac')
        # Ruby tools
        $rubyTools = @('gem', 'bundler', 'ruby', 'rake')
        # PHP tools
        $phpTools = @('composer', 'pecl', 'pear', 'php')
        # .NET tools
        $dotnetTools = @('nuget', 'dotnet', 'paket')
        # Dart tools
        $dartTools = @('dart', 'flutter', 'pub')
        # Elixir tools
        $elixirTools = @('mix', 'hex', 'elixir', 'iex')
        
        $toolLower = $ToolName.ToLower()
        
        if ($pythonManagers -contains $toolLower) {
            $ToolType = 'python-package'
        }
        elseif ($nodeManagers -contains $toolLower) {
            $ToolType = 'node-package'
        }
        elseif ($pythonRuntimes -contains $toolLower) {
            $ToolType = 'python-runtime'
        }
        elseif ($rustTools -contains $toolLower) {
            $ToolType = 'rust-package'
        }
        elseif ($goTools -contains $toolLower) {
            $ToolType = 'go-package'
        }
        elseif ($javaTools -contains $toolLower) {
            $ToolType = 'java-build-tool'
        }
        elseif ($rubyTools -contains $toolLower) {
            $ToolType = 'ruby-package'
        }
        elseif ($phpTools -contains $toolLower) {
            $ToolType = 'php-package'
        }
        elseif ($dotnetTools -contains $toolLower) {
            $ToolType = 'dotnet-package'
        }
        elseif ($dartTools -contains $toolLower) {
            $ToolType = 'dart-package'
        }
        elseif ($elixirTools -contains $toolLower) {
            $ToolType = 'elixir-package'
        }
        # Check if it's a Python package (common patterns)
        elseif ($ToolName -match '^(pip|poetry|pipenv|hatch|pdm|rye|uv|conda)') {
            $ToolType = 'python-package'
        }
        # Check if it's a Node package (common patterns)
        elseif ($ToolName -match '^(npm|pnpm|yarn|bun)') {
            $ToolType = 'node-package'
        }
        # Check if it's a Rust tool (cargo-*)
        elseif ($ToolName -match '^cargo-') {
            $ToolType = 'rust-package'
        }
        # Check if it's a Go tool
        elseif ($ToolName -match '^(go-|golang)') {
            $ToolType = 'go-package'
        }
    }
    
    # Handle Python package managers
    if ($ToolType -eq 'python-package') {
        # Try to use Python package manager preference
        if (Get-Command Get-PythonPackageManagerPreference -ErrorAction SilentlyContinue) {
            try {
                $pmInfo = Get-PythonPackageManagerPreference
                if ($pmInfo -and $pmInfo.Available -and $pmInfo.Manager) {
                    $manager = $pmInfo.Manager
                    
                    # Generate install command based on manager
                    $preferredCmd = switch ($manager) {
                        'uv' {
                            "uv tool install $ToolName"
                        }
                        'pip' {
                            # Check if we have a preferred Python runtime
                            $pythonCmd = if (Get-Command Get-PythonExecutable -ErrorAction SilentlyContinue) {
                                try {
                                    $pythonExe = Get-PythonExecutable
                                    if ($pythonExe) {
                                        $pythonExe
                                    }
                                    else {
                                        'python'
                                    }
                                }
                                catch {
                                    'python'
                                }
                            }
                            else {
                                'python'
                            }
                            "$pythonCmd -m pip install $ToolName"
                        }
                        'conda' {
                            "conda install -c conda-forge $ToolName"
                        }
                        'poetry' {
                            "poetry add $ToolName"
                        }
                        'pipenv' {
                            "pipenv install $ToolName"
                        }
                        default {
                            "pip install $ToolName"
                        }
                    }
                    
                    # Build fallback chain for Python package managers
                    $fallbackMethods = @()
                    $pythonCmd = if (Get-Command Get-PythonExecutable -ErrorAction SilentlyContinue) {
                        try {
                            $exe = Get-PythonExecutable
                            if ($exe) { $exe } else { 'python' }
                        }
                        catch { 'python' }
                    }
                    else { 'python' }
                    
                    # Add alternative Python package managers as fallbacks
                    if ($manager -ne 'uv' -and (Test-CommandAvailable -CommandName 'uv')) {
                        $fallbackMethods += "uv tool install $ToolName"
                    }
                    if ($manager -ne 'pip' -and (Test-CommandAvailable -CommandName 'pip')) {
                        $fallbackMethods += "$pythonCmd -m pip install $ToolName"
                    }
                    if ($manager -ne 'poetry' -and (Test-CommandAvailable -CommandName 'poetry')) {
                        $fallbackMethods += "poetry add $ToolName"
                    }
                    
                    # Generate fallback chain
                    $fallbackChain = Get-InstallMethodFallbackChain -PreferredMethod $preferredCmd -FallbackMethods $fallbackMethods -MaxFallbacks 2
                    
                    if ($fallbackChain) {
                        return "Install with: $fallbackChain"
                    }
                    else {
                        return "Install with: $preferredCmd"
                    }
                }
            }
            catch {
                # Fall through to default
            }
        }
        
        # Fallback: use default or generate based on common patterns
        if ($DefaultInstallCommand) {
            return "Install with: $DefaultInstallCommand"
        }
        
        # Smart fallback based on tool name
        # Use platform-aware system package manager detection
        $platform = if (Get-Command Get-Platform -ErrorAction SilentlyContinue) {
            try { (Get-Platform).Name } catch { 'Windows' }
        }
        else {
            if ($IsWindows -or $PSVersionTable.PSVersion.Major -lt 6) { 'Windows' }
            elseif ($IsLinux) { 'Linux' }
            elseif ($IsMacOS) { 'macOS' }
            else { 'Windows' }
        }
        
        $hasScoop = Test-CommandAvailable -CommandName 'scoop'
        $hasBrew = Test-CommandAvailable -CommandName 'brew'
        
        if ($ToolName -eq 'uv') {
            $runtimeInstall = switch ($platform) {
                'Windows' { if ($hasScoop) { "scoop install uv" } else { "pip install uv" } }
                'Linux' { "curl -LsSf https://astral.sh/uv/install.sh | sh" }
                'macOS' { if ($hasBrew) { "brew install uv" } else { "pip install uv" } }
                default { "pip install uv" }
            }
            return "Install with: $runtimeInstall"
        }
        elseif ($ToolName -eq 'poetry') {
            $runtimeInstall = switch ($platform) {
                'Windows' { if ($hasScoop) { "scoop install poetry" } else { "pip install poetry" } }
                'Linux' { "curl -sSL https://install.python-poetry.org | python3 -" }
                'macOS' { if ($hasBrew) { "brew install poetry" } else { "pip install poetry" } }
                default { "pip install poetry" }
            }
            return "Install with: $runtimeInstall (or: uv tool install poetry, or: pip install poetry)"
        }
        elseif ($ToolName -eq 'pipenv') {
            $runtimeInstall = switch ($platform) {
                'Windows' { if ($hasScoop) { "scoop install pipenv" } else { "pip install pipenv" } }
                'Linux' { "pip install pipenv" }
                'macOS' { if ($hasBrew) { "brew install pipenv" } else { "pip install pipenv" } }
                default { "pip install pipenv" }
            }
            return "Install with: $runtimeInstall (or: uv tool install pipenv)"
        }
        elseif ($ToolName -eq 'hatch') {
            $runtimeInstall = switch ($platform) {
                'Windows' { if ($hasScoop) { "scoop install hatch" } else { "pip install hatch" } }
                'Linux' { "pip install hatch" }
                'macOS' { if ($hasBrew) { "brew install hatch" } else { "pip install hatch" } }
                default { "pip install hatch" }
            }
            return "Install with: $runtimeInstall (or: uv tool install hatch)"
        }
        else {
            return "Install with: pip install $ToolName (or: uv tool install $ToolName)"
        }
    }
    
    # Handle Node package managers
    if ($ToolType -eq 'node-package') {
        # Try to use Node package manager preference
        if (Get-Command Get-NodePackageManagerPreference -ErrorAction SilentlyContinue) {
            try {
                $pmInfo = Get-NodePackageManagerPreference
                if ($pmInfo -and $pmInfo.Available -and $pmInfo.Manager) {
                    $manager = $pmInfo.Manager
                    
                    # Generate install command based on manager
                    $preferredCmd = switch ($manager) {
                        'pnpm' {
                            "pnpm add -g $ToolName"
                        }
                        'npm' {
                            "npm install -g $ToolName"
                        }
                        'yarn' {
                            "yarn global add $ToolName"
                        }
                        'bun' {
                            "bun add -g $ToolName"
                        }
                        default {
                            "npm install -g $ToolName"
                        }
                    }
                    
                    # Build fallback chain for Node package managers
                    $fallbackMethods = @()
                    
                    # Add alternative Node package managers as fallbacks
                    if ($manager -ne 'pnpm' -and (Test-CommandAvailable -CommandName 'pnpm')) {
                        $fallbackMethods += "pnpm add -g $ToolName"
                    }
                    if ($manager -ne 'npm' -and (Test-CommandAvailable -CommandName 'npm')) {
                        $fallbackMethods += "npm install -g $ToolName"
                    }
                    if ($manager -ne 'yarn' -and (Test-CommandAvailable -CommandName 'yarn')) {
                        $fallbackMethods += "yarn global add $ToolName"
                    }
                    if ($manager -ne 'bun' -and (Test-CommandAvailable -CommandName 'bun')) {
                        $fallbackMethods += "bun add -g $ToolName"
                    }
                    
                    # Generate fallback chain
                    $fallbackChain = Get-InstallMethodFallbackChain -PreferredMethod $preferredCmd -FallbackMethods $fallbackMethods -MaxFallbacks 2
                    
                    if ($fallbackChain) {
                        return "Install with: $fallbackChain"
                    }
                    else {
                        return "Install with: $preferredCmd"
                    }
                }
            }
            catch {
                # Fall through to default
            }
        }
        
        # Fallback: use default or generate based on common patterns
        if ($DefaultInstallCommand) {
            return "Install with: $DefaultInstallCommand"
        }
        
        # Smart fallback based on tool name
        # Use platform-aware system package manager for runtime installs
        $systemPmCmd = if ($env:PS_SYSTEM_PACKAGE_MANAGER) {
            $env:PS_SYSTEM_PACKAGE_MANAGER.ToLower()
        }
        else {
            'auto'
        }
        
        $platform = if (Get-Command Get-Platform -ErrorAction SilentlyContinue) {
            try { (Get-Platform).Name } catch { 'Windows' }
        }
        else {
            if ($IsWindows -or $PSVersionTable.PSVersion.Major -lt 6) { 'Windows' }
            elseif ($IsLinux) { 'Linux' }
            elseif ($IsMacOS) { 'macOS' }
            else { 'Windows' }
        }
        
        $hasScoop = Test-CommandAvailable -CommandName 'scoop'
        $hasWinget = Test-CommandAvailable -CommandName 'winget'
        $hasBrew = Test-CommandAvailable -CommandName 'brew'
        
        if ($ToolName -eq 'npm') {
            $runtimeInstall = switch ($platform) {
                'Windows' {
                    if (($systemPmCmd -eq 'scoop' -and $hasScoop) -or ($systemPmCmd -eq 'auto' -and $hasScoop)) {
                        "scoop install nodejs"
                    }
                    elseif ($hasWinget) {
                        "winget install OpenJS.NodeJS"
                    }
                    else {
                        "scoop install nodejs (or winget install OpenJS.NodeJS)"
                    }
                }
                'Linux' { "sudo apt install nodejs npm (or use your distribution's package manager)" }
                'macOS' {
                    if (($systemPmCmd -eq 'homebrew' -and $hasBrew) -or ($systemPmCmd -eq 'auto' -and $hasBrew)) {
                        "brew install node"
                    }
                    else {
                        "brew install node"
                    }
                }
                default { Get-SystemInstallCommand -ToolName 'nodejs' }
            }
            return "Install with: $runtimeInstall"
        }
        elseif ($ToolName -eq 'pnpm') {
            $runtimeInstall = switch ($platform) {
                'Windows' {
                    if (($systemPmCmd -eq 'scoop' -and $hasScoop) -or ($systemPmCmd -eq 'auto' -and $hasScoop)) {
                        "scoop install pnpm"
                    }
                    elseif ($hasWinget) {
                        "winget install pnpm"
                    }
                    else {
                        "scoop install pnpm"
                    }
                }
                'Linux' { "npm install -g pnpm (or sudo apt install pnpm)" }
                'macOS' {
                    if (($systemPmCmd -eq 'homebrew' -and $hasBrew) -or ($systemPmCmd -eq 'auto' -and $hasBrew)) {
                        "brew install pnpm"
                    }
                    else {
                        "npm install -g pnpm"
                    }
                }
                default { Get-SystemInstallCommand -ToolName 'pnpm' }
            }
            return "Install with: $runtimeInstall"
        }
        elseif ($ToolName -eq 'yarn') {
            $runtimeInstall = switch ($platform) {
                'Windows' {
                    if (($systemPmCmd -eq 'scoop' -and $hasScoop) -or ($systemPmCmd -eq 'auto' -and $hasScoop)) {
                        "scoop install yarn"
                    }
                    elseif ($hasWinget) {
                        "winget install Yarn.Yarn"
                    }
                    else {
                        "scoop install yarn"
                    }
                }
                'Linux' { "npm install -g yarn (or sudo apt install yarn)" }
                'macOS' {
                    if (($systemPmCmd -eq 'homebrew' -and $hasBrew) -or ($systemPmCmd -eq 'auto' -and $hasBrew)) {
                        "brew install yarn"
                    }
                    else {
                        "npm install -g yarn"
                    }
                }
                default { Get-SystemInstallCommand -ToolName 'yarn' }
            }
            return "Install with: $runtimeInstall"
        }
        elseif ($ToolName -eq 'bun') {
            $runtimeInstall = switch ($platform) {
                'Windows' {
                    if (($systemPmCmd -eq 'scoop' -and $hasScoop) -or ($systemPmCmd -eq 'auto' -and $hasScoop)) {
                        "scoop install bun"
                    }
                    elseif ($hasWinget) {
                        "winget install Oven-sh.Bun"
                    }
                    else {
                        "scoop install bun"
                    }
                }
                'Linux' { "curl -fsSL https://bun.sh/install | bash" }
                'macOS' {
                    if (($systemPmCmd -eq 'homebrew' -and $hasBrew) -or ($systemPmCmd -eq 'auto' -and $hasBrew)) {
                        "brew install bun"
                    }
                    else {
                        "curl -fsSL https://bun.sh/install | bash"
                    }
                }
                default { Get-SystemInstallCommand -ToolName 'bun' }
            }
            return "Install with: $runtimeInstall"
        }
        else {
            return "Install with: npm install -g $ToolName"
        }
    }
    
    # Handle Python runtime
    if ($ToolType -eq 'python-runtime') {
        # Check for Python runtime preference
        $pythonRuntime = if ($env:PS_PYTHON_RUNTIME) {
            $env:PS_PYTHON_RUNTIME.ToLower()
        }
        else {
            'auto'
        }
        
        # Try to detect Python executable
        if (Get-Command Get-PythonExecutable -ErrorAction SilentlyContinue) {
            try {
                $pythonExe = Get-PythonExecutable
                if ($pythonExe) {
                    # If it's a command name (not a path), use it directly
                    if ($pythonExe -notmatch '[\\/]') {
                        $pythonInstall = Get-SystemInstallCommand -ToolName 'python'
                        return "Install with: $pythonInstall (or ensure $pythonExe is in PATH)"
                    }
                }
            }
            catch {
                # Fall through
            }
        }
        
        # Fallback based on preference and platform
        $platform = if (Get-Command Get-Platform -ErrorAction SilentlyContinue) {
            try { (Get-Platform).Name } catch { 'Windows' }
        }
        else {
            if ($IsWindows -or $PSVersionTable.PSVersion.Major -lt 6) { 'Windows' }
            elseif ($IsLinux) { 'Linux' }
            elseif ($IsMacOS) { 'macOS' }
            else { 'Windows' }
        }
        
        $hasScoop = Test-CommandAvailable -CommandName 'scoop'
        $hasBrew = Test-CommandAvailable -CommandName 'brew'
        
        if ($pythonRuntime -ne 'auto' -and $pythonRuntime -in @('python', 'python3', 'py')) {
            $runtimeInstall = switch ($platform) {
                'Windows' {
                    if ($hasScoop) {
                        "scoop install python (or ensure $pythonRuntime is in PATH)"
                    }
                    else {
                        "Install Python from python.org (or ensure $pythonRuntime is in PATH)"
                    }
                }
                'Linux' { "sudo apt install python3 (or use your distribution's package manager)" }
                'macOS' {
                    if ($hasBrew) {
                        "brew install python3 (or ensure $pythonRuntime is in PATH)"
                    }
                    else {
                        "Install Python from python.org (or ensure $pythonRuntime is in PATH)"
                    }
                }
                default { "$(Get-SystemInstallCommand -ToolName 'python') (or ensure $pythonRuntime is in PATH)" }
            }
            return "Install with: $runtimeInstall"
        }
        
        $runtimeInstall = switch ($platform) {
            'Windows' {
                if ($hasScoop) {
                    "scoop install python"
                }
                else {
                    "Install Python from python.org"
                }
            }
            'Linux' { "sudo apt install python3 (or use your distribution's package manager)" }
            'macOS' {
                if ($hasBrew) {
                    "brew install python3"
                }
                else {
                    "Install Python from python.org"
                }
            }
            default { Get-SystemInstallCommand -ToolName 'python' }
        }
        return "Install with: $runtimeInstall"
    }
    
    # Handle Rust package managers
    if ($ToolType -eq 'rust-package') {
        $preference = if ($env:PS_RUST_PACKAGE_MANAGER) {
            $env:PS_RUST_PACKAGE_MANAGER.ToLower()
        }
        else {
            'auto'
        }
        
        # Check for cargo-binstall (faster binary installer)
        $hasBinstall = Test-CommandAvailable -CommandName 'cargo-binstall'
        $hasCargo = Test-CommandAvailable -CommandName 'cargo'
        
        if ($preference -eq 'cargo-binstall' -and $hasBinstall) {
            return "Install with: cargo-binstall $ToolName"
        }
        elseif ($preference -eq 'cargo' -and $hasCargo) {
            return "Install with: cargo install $ToolName"
        }
        elseif ($preference -eq 'auto') {
            if ($hasBinstall) {
                return "Install with: cargo-binstall $ToolName (or: cargo install $ToolName)"
            }
            elseif ($hasCargo) {
                return "Install with: cargo install $ToolName"
            }
        }
        
        # Fallback
        if ($DefaultInstallCommand) {
            return "Install with: $DefaultInstallCommand"
        }
        
        if ($ToolName -eq 'cargo-binstall') {
            return "Install with: cargo install cargo-binstall"
        }
        elseif ($ToolName -eq 'cargo' -or $ToolName -eq 'rustup') {
            $runtimeInstall = switch (Get-InstallHintPlatform) {
                'Windows' {
                    if (Test-CommandAvailable -CommandName 'scoop') { "scoop install rustup" }
                    else { Get-SystemInstallCommand -ToolName 'rustup' }
                }
                'Linux' { "curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh" }
                'macOS' {
                    if (Test-CommandAvailable -CommandName 'brew') { "brew install rustup" }
                    else { "curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh" }
                }
                default { Get-SystemInstallCommand -ToolName 'rustup' }
            }
            return "Install with: $runtimeInstall"
        }
        else {
            $rustupInstall = Get-SystemInstallCommand -ToolName 'rustup'
            return "Install with: cargo install $ToolName (or: $rustupInstall)"
        }
    }
    
    # Handle Go package managers
    if ($ToolType -eq 'go-package') {
        $preference = if ($env:PS_GO_PACKAGE_MANAGER) {
            $env:PS_GO_PACKAGE_MANAGER.ToLower()
        }
        else {
            'auto'
        }
        
        $hasGo = Test-CommandAvailable -CommandName 'go'
        
        if ($hasGo) {
            if ($preference -eq 'go-install') {
                return "Install with: go install $ToolName@latest"
            }
            elseif ($preference -eq 'go-get') {
                return "Install with: go get $ToolName"
            }
            else {
                # Auto: prefer go install (modern)
                return "Install with: go install $ToolName@latest"
            }
        }
        
        # Fallback
        if ($DefaultInstallCommand) {
            return "Install with: $DefaultInstallCommand"
        }
        
        if ($ToolName -eq 'go') {
            return "Install with: $(Get-SystemInstallCommand -ToolName 'go')"
        }
        else {
            $goInstall = Get-SystemInstallCommand -ToolName 'go'
            return "Install with: go install $ToolName@latest (or: $goInstall)"
        }
    }
    
    # Handle Java build tools
    if ($ToolType -eq 'java-build-tool') {
        $preference = if ($env:PS_JAVA_BUILD_TOOL) {
            $env:PS_JAVA_BUILD_TOOL.ToLower()
        }
        else {
            'auto'
        }
        
        # Check availability
        $hasMaven = Test-CommandAvailable -CommandName 'mvn'
        $hasGradle = Test-CommandAvailable -CommandName 'gradle'
        $hasSbt = Test-CommandAvailable -CommandName 'sbt'
        
        if ($preference -eq 'maven' -and $hasMaven) {
            return "Install with: mvn install (or: $(Get-SystemInstallCommand -ToolName 'maven'))"
        }
        elseif ($preference -eq 'gradle' -and $hasGradle) {
            return "Install with: gradle build (or: $(Get-SystemInstallCommand -ToolName 'gradle'))"
        }
        elseif ($preference -eq 'sbt' -and $hasSbt) {
            return "Install with: sbt compile (or: $(Get-SystemInstallCommand -ToolName 'sbt'))"
        }
        elseif ($preference -eq 'auto') {
            if ($hasMaven) {
                return "Install with: mvn install (or: $(Get-SystemInstallCommand -ToolName 'maven'))"
            }
            elseif ($hasGradle) {
                return "Install with: gradle build (or: $(Get-SystemInstallCommand -ToolName 'gradle'))"
            }
            elseif ($hasSbt) {
                return "Install with: sbt compile (or: $(Get-SystemInstallCommand -ToolName 'sbt'))"
            }
        }
        
        # Fallback
        if ($DefaultInstallCommand) {
            return "Install with: $DefaultInstallCommand"
        }
        
        if ($ToolName -match '^mvn|maven') {
            return "Install with: $(Get-SystemInstallCommand -ToolName 'maven')"
        }
        elseif ($ToolName -eq 'gradle') {
            return "Install with: $(Get-SystemInstallCommand -ToolName 'gradle')"
        }
        elseif ($ToolName -eq 'sbt') {
            return "Install with: $(Get-SystemInstallCommand -ToolName 'sbt')"
        }
        else {
            return "Install with: $(Get-SystemInstallCommand -ToolName $ToolName)"
        }
    }
    
    # Handle Ruby package managers
    if ($ToolType -eq 'ruby-package') {
        $preference = if ($env:PS_RUBY_PACKAGE_MANAGER) {
            $env:PS_RUBY_PACKAGE_MANAGER.ToLower()
        }
        else {
            'auto'
        }
        
        # Use Test-CommandAvailable if available, otherwise fall back to Get-Command
        $testCmd = if (Get-Command Test-CommandAvailable -ErrorAction SilentlyContinue) {
            { param($name) Test-CommandAvailable -CommandName $name }
        }
        else {
            { param($name) [bool](Get-Command $name -ErrorAction SilentlyContinue) }
        }
        
        $hasGem = & $testCmd 'gem'
        $hasBundler = & $testCmd 'bundler'
        $hasScoop = & $testCmd 'scoop'
        
        if ($preference -eq 'bundler' -and $hasBundler) {
            return "Install with: bundle add $ToolName"
        }
        elseif ($preference -eq 'gem' -and $hasGem) {
            return "Install with: gem install $ToolName"
        }
        elseif ($preference -eq 'auto') {
            if ($hasBundler) {
                return "Install with: bundle add $ToolName (or: gem install $ToolName)"
            }
            elseif ($hasGem) {
                return "Install with: gem install $ToolName"
            }
        }
        
        # Fallback
        if ($DefaultInstallCommand) {
            return "Install with: $DefaultInstallCommand"
        }
        
        # Check if gem/ruby needs to be installed first
        if ($ToolName -eq 'gem' -or $ToolName -eq 'ruby') {
            return "Install with: $(Get-SystemInstallCommand -ToolName 'ruby')"
        }
        elseif ($ToolName -eq 'bundler') {
            if ($hasGem) {
                return "Install with: gem install bundler"
            }
            else {
                $rubyInstall = Get-SystemInstallCommand -ToolName 'ruby'
                return "Install with: $rubyInstall (then: gem install bundler)"
            }
        }
        else {
            # For other ruby packages (like cocoapods)
            if ($hasGem) {
                return "Install with: gem install $ToolName"
            }
            else {
                $rubyInstall = Get-SystemInstallCommand -ToolName 'ruby'
                return "Install with: $rubyInstall (then: gem install $ToolName)"
            }
        }
    }
    
    # Handle PHP package managers
    if ($ToolType -eq 'php-package') {
        $preference = if ($env:PS_PHP_PACKAGE_MANAGER) {
            $env:PS_PHP_PACKAGE_MANAGER.ToLower()
        }
        else {
            'auto'
        }
        
        $hasComposer = Test-CommandAvailable -CommandName 'composer'
        $hasPecl = Test-CommandAvailable -CommandName 'pecl'
        $hasPear = Test-CommandAvailable -CommandName 'pear'
        
        if ($preference -eq 'composer' -and $hasComposer) {
            return "Install with: composer require $ToolName"
        }
        elseif ($preference -eq 'pecl' -and $hasPecl) {
            return "Install with: pecl install $ToolName"
        }
        elseif ($preference -eq 'pear' -and $hasPear) {
            return "Install with: pear install $ToolName"
        }
        elseif ($preference -eq 'auto') {
            if ($hasComposer) {
                return "Install with: composer require $ToolName"
            }
            elseif ($hasPecl) {
                return "Install with: pecl install $ToolName"
            }
            elseif ($hasPear) {
                return "Install with: pear install $ToolName"
            }
        }
        
        # Fallback
        if ($DefaultInstallCommand) {
            return "Install with: $DefaultInstallCommand"
        }
        
        if ($ToolName -eq 'composer') {
            return "Install with: $(Get-SystemInstallCommand -ToolName 'composer')"
        }
        elseif ($ToolName -eq 'php') {
            return "Install with: $(Get-SystemInstallCommand -ToolName 'php')"
        }
        else {
            $composerInstall = Get-SystemInstallCommand -ToolName 'composer'
            return "Install with: composer require $ToolName (or: $composerInstall)"
        }
    }
    
    # Handle .NET package managers
    if ($ToolType -eq 'dotnet-package') {
        $preference = if ($env:PS_DOTNET_PACKAGE_MANAGER) {
            $env:PS_DOTNET_PACKAGE_MANAGER.ToLower()
        }
        else {
            'auto'
        }
        
        $hasDotnet = Test-CommandAvailable -CommandName 'dotnet'
        $hasNuget = Test-CommandAvailable -CommandName 'nuget'
        
        if ($preference -eq 'dotnet' -and $hasDotnet) {
            return "Install with: dotnet add package $ToolName"
        }
        elseif ($preference -eq 'nuget' -and $hasNuget) {
            return "Install with: nuget install $ToolName"
        }
        elseif ($preference -eq 'auto') {
            if ($hasDotnet) {
                return "Install with: dotnet add package $ToolName"
            }
            elseif ($hasNuget) {
                return "Install with: nuget install $ToolName"
            }
        }
        
        # Fallback
        if ($DefaultInstallCommand) {
            return "Install with: $DefaultInstallCommand"
        }
        
        if ($ToolName -eq 'dotnet') {
            return "Install with: $(Get-SystemInstallCommand -ToolName 'dotnet-sdk')"
        }
        elseif ($ToolName -eq 'nuget') {
            $nugetInstall = Get-SystemInstallCommand -ToolName 'nuget'
            return "Install with: dotnet tool install -g NuGet.CommandLine (or: $nugetInstall)"
        }
        else {
            $dotnetInstall = Get-SystemInstallCommand -ToolName 'dotnet-sdk'
            return "Install with: dotnet add package $ToolName (or: $dotnetInstall)"
        }
    }
    
    # Handle Dart package managers
    if ($ToolType -eq 'dart-package') {
        $preference = if ($env:PS_DART_PACKAGE_MANAGER) {
            $env:PS_DART_PACKAGE_MANAGER.ToLower()
        }
        else {
            'auto'
        }
        
        $hasFlutter = Test-CommandAvailable -CommandName 'flutter'
        $hasDart = Test-CommandAvailable -CommandName 'dart'
        
        if ($preference -eq 'flutter' -and $hasFlutter) {
            return "Install with: flutter pub add $ToolName"
        }
        elseif ($preference -eq 'pub' -and $hasDart) {
            return "Install with: dart pub add $ToolName"
        }
        elseif ($preference -eq 'auto') {
            if ($hasFlutter) {
                return "Install with: flutter pub add $ToolName"
            }
            elseif ($hasDart) {
                return "Install with: dart pub add $ToolName"
            }
        }
        
        # Fallback
        if ($DefaultInstallCommand) {
            return "Install with: $DefaultInstallCommand"
        }
        
        if ($ToolName -eq 'flutter') {
            return "Install with: $(Get-SystemInstallCommand -ToolName 'flutter')"
        }
        elseif ($ToolName -eq 'dart') {
            return "Install with: $(Get-SystemInstallCommand -ToolName 'dart-sdk')"
        }
        else {
            $dartInstall = Get-SystemInstallCommand -ToolName 'dart-sdk'
            return "Install with: dart pub add $ToolName (or: $dartInstall)"
        }
    }
    
    # Handle Elixir package managers
    if ($ToolType -eq 'elixir-package') {
        $preference = if ($env:PS_ELIXIR_PACKAGE_MANAGER) {
            $env:PS_ELIXIR_PACKAGE_MANAGER.ToLower()
        }
        else {
            'auto'
        }
        
        $hasMix = Test-CommandAvailable -CommandName 'mix'
        $hasHex = Test-CommandAvailable -CommandName 'hex'
        
        if ($preference -eq 'mix' -and $hasMix) {
            return "Install with: mix deps.get (or: mix archive.install hex $ToolName)"
        }
        elseif ($preference -eq 'hex' -and $hasHex) {
            return "Install with: mix hex.install $ToolName"
        }
        elseif ($preference -eq 'auto') {
            if ($hasMix) {
                return "Install with: mix deps.get (or: mix archive.install hex $ToolName)"
            }
        }
        
        # Fallback
        if ($DefaultInstallCommand) {
            return "Install with: $DefaultInstallCommand"
        }
        
        if ($ToolName -eq 'mix' -or $ToolName -eq 'elixir') {
            return "Install with: $(Get-SystemInstallCommand -ToolName 'elixir')"
        }
        else {
            $elixirInstall = Get-SystemInstallCommand -ToolName 'elixir'
            return "Install with: mix deps.get (or: $elixirInstall)"
        }
    }
    
    # Generic fallback - use platform-aware system package manager with fallback chain
    if ($DefaultInstallCommand) {
        return "Install with: $DefaultInstallCommand"
    }
    
    # Get system package manager preference
    $systemPmPreference = if ($env:PS_SYSTEM_PACKAGE_MANAGER) {
        $env:PS_SYSTEM_PACKAGE_MANAGER.ToLower()
    }
    else {
        'auto'
    }
    
    # Use the fallback chain function
    $fallbackInfo = Get-SystemPackageManagerFallbackChain -ToolName $ToolName -PreferredManager $systemPmPreference
    
    if ($fallbackInfo.FallbackChain) {
        return "Install with: $($fallbackInfo.FallbackChain)"
    }
    
    # Fallback if function fails - use simple detection
    $platform = $fallbackInfo.Platform
    $hasScoop = Test-CommandAvailable -CommandName 'scoop'
    $hasWinget = Test-CommandAvailable -CommandName 'winget'
    $hasChoco = Test-CommandAvailable -CommandName 'choco'
    
    $installCmd = switch ($platform) {
        'Windows' {
            if ($hasScoop) {
                "scoop install $ToolName"
            }
            elseif ($hasWinget) {
                "winget install $ToolName"
            }
            elseif ($hasChoco) {
                "choco install $ToolName -y"
            }
            else {
                "scoop install $ToolName (or: winget install $ToolName, or: choco install $ToolName -y)"
            }
        }
        'Linux' {
            $hasApt = Test-CommandAvailable -CommandName 'apt'
            $hasDnf = Test-CommandAvailable -CommandName 'dnf'
            $hasYum = Test-CommandAvailable -CommandName 'yum'
            $hasPacman = Test-CommandAvailable -CommandName 'pacman'
            
            if ($hasApt) {
                "sudo apt install $ToolName"
            }
            elseif ($hasDnf) {
                "sudo dnf install $ToolName"
            }
            elseif ($hasYum) {
                "sudo yum install $ToolName"
            }
            elseif ($hasPacman) {
                "sudo pacman -S $ToolName"
            }
            else {
                "sudo apt install $ToolName (or: sudo dnf install $ToolName, or: sudo yum install $ToolName)"
            }
        }
        'macOS' {
            $hasBrew = Test-CommandAvailable -CommandName 'brew'
            if ($hasBrew) {
                "brew install $ToolName"
            }
            else {
                "brew install $ToolName"
            }
        }
        default {
            Get-SystemInstallCommand -ToolName $ToolName
        }
    }
    
    return "Install with: $installCmd"
}

function global:Invoke-MissingToolWarning {
    <#
.SYNOPSIS
        Resolves an install hint and emits a missing-tool warning in one call.

    .DESCRIPTION
        Combines Get-PreferenceAwareInstallHint and Write-MissingToolWarning into a
        single helper to eliminate the repeated 7-12 line boilerplate at every
        missing-tool branch.  When Get-PreferenceAwareInstallHint is not yet loaded
        the DefaultInstallCommand is used verbatim as the fallback hint, so call
        sites always produce a useful message even during early profile loading.

    .PARAMETER ToolName
        The canonical tool name (passed to both hint resolver and warning emitter).

    .PARAMETER ToolType
        The tool type category forwarded to Get-PreferenceAwareInstallHint
        (e.g. 'node-package', 'python-package', 'rust-package').

    .PARAMETER DefaultInstallCommand
        Fallback install hint string used when hint resolution is unavailable.

    .PARAMETER Tool
        Display name override for the warning message.  Defaults to ToolName.

    .PARAMETER InstallPackageName
        Package name override for system package managers when it differs from ToolName.

    .PARAMETER AdditionalHint
        Optional text appended to the resolved install hint when not already present.
.EXAMPLE
    Invoke-MissingToolWarning -ToolName 'docker'
#>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$ToolName,

        [string]$ToolType = 'generic',

        [string]$DefaultInstallCommand,

        [string]$Tool,

        [string]$InstallPackageName,

        [string]$AdditionalHint
    )

    $displayTool = if ($Tool) { $Tool } else { $ToolName }

    $installHint = if (Get-Command Get-PlatformInstallHint -ErrorAction SilentlyContinue) {
        $splat = @{ ToolName = $ToolName; ToolType = $ToolType }
        if ($InstallPackageName) { $splat['InstallPackageName'] = $InstallPackageName }
        Get-PlatformInstallHint @splat
    }
    elseif (Get-Command Get-PreferenceAwareInstallHint -ErrorAction SilentlyContinue) {
        $splat = @{ ToolName = $ToolName; ToolType = $ToolType }
        if ($DefaultInstallCommand) { $splat['DefaultInstallCommand'] = $DefaultInstallCommand }
        Get-PreferenceAwareInstallHint @splat
    }
    elseif ($DefaultInstallCommand) {
        "Install with: $DefaultInstallCommand"
    }
    else {
        $null
    }

    if ($AdditionalHint -and $installHint -and $installHint -notmatch [regex]::Escape($AdditionalHint.Trim())) {
        $installHint += " $AdditionalHint"
    }

    if (Get-Command Write-MissingToolWarning -ErrorAction SilentlyContinue) {
        Write-MissingToolWarning -Tool $displayTool -InstallHint $installHint
    }
    else {
        $hint = if ($installHint) { " $installHint" } else { '' }
        Write-Warning "$displayTool is not installed.$hint"
    }
}

<#
.SYNOPSIS
    Detects the current platform for install hint resolution.

.OUTPUTS
    System.String
#>
function global:Get-InstallHintPlatform {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    if (Get-Command Get-Platform -ErrorAction SilentlyContinue) {
        try {
            return (Get-Platform).Name
        }
        catch {
            # Fall through to basic detection
        }
    }

    if ($IsWindows -or $PSVersionTable.PSVersion.Major -lt 6) { return 'Windows' }
    if ($IsLinux) { return 'Linux' }
    if ($IsMacOS) { return 'macOS' }
    return 'Windows'
}

<#
.SYNOPSIS
    Returns a bare platform-aware system package manager install command.

.DESCRIPTION
    Uses Get-SystemPackageManagerFallbackChain when available, otherwise falls
    back to platform-appropriate default package managers.

.PARAMETER ToolName
    Package or tool name to install.

.OUTPUTS
    System.String
#>
function global:Get-SystemInstallCommand {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$ToolName
    )

    if (Get-Command Get-SystemPackageManagerFallbackChain -ErrorAction SilentlyContinue) {
        $fallbackInfo = Get-SystemPackageManagerFallbackChain -ToolName $ToolName
        if ($fallbackInfo.FallbackChain) {
            return $fallbackInfo.FallbackChain
        }
    }

    $platform = Get-InstallHintPlatform
    switch ($platform) {
        'Windows' {
            return "scoop install $ToolName (or: winget install $ToolName, or: choco install $ToolName -y)"
        }
        'Linux' {
            return "sudo apt install $ToolName (or: sudo dnf install $ToolName, or: sudo pacman -S $ToolName)"
        }
        'macOS' {
            return "brew install $ToolName"
        }
        default {
            return "sudo apt install $ToolName"
        }
    }
}

<#
.SYNOPSIS
    Maps command names to package names used by system package managers.

.DESCRIPTION
    Normalizes executable names such as rg, magick, and psql to the package
    names expected by Scoop, apt, pacman, and similar managers.

.PARAMETER ToolName
    Command or tool name to normalize.

.OUTPUTS
    System.String

.EXAMPLE
    Resolve-InstallPackageName -ToolName 'rg'
#>
function global:Resolve-InstallPackageName {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$ToolName
    )

    $aliases = @{
        'http'     = 'httpie'
        'rg'       = 'ripgrep'
        'clamscan' = 'clamav'
        'az'       = 'azure-cli'
        'azd'      = 'azure-developer-cli'
        'mc'       = 'minio-client'
        'dotnet'   = 'dotnet-sdk'
        'mvn'      = 'maven'
        'dart'     = 'dart-sdk'
        'firebase' = 'firebase-tools'
        'supabase' = 'supabase-beta'
        'conda'    = 'miniconda3'
        'btm'      = 'bottom'
        'heroku'   = 'heroku-cli'
        'tofu'     = 'opentofu'
        'fly'      = 'flyctl'
        'magick'               = 'imagemagick'
        'pdflatex'             = 'miktex'
        'yt-dlp-nightly'       = 'yt-dlp'
        'twitchdownloader-cli' = 'twitchdownloader'
        'ipinfo-cli'           = 'ipinfo'
        'handbrake-cli'        = 'handbrake'
        'mkvmerge'             = 'mkvtoolnix'
        'neovim-nightly'       = 'neovim'
        'wezterm-nightly'      = 'wezterm'
        'zed-nightly'          = 'zed'
        'lapce-nightly'        = 'lapce'
        'android-studio-canary' = 'android-studio'
        'openscad-dev'         = 'openscad'
        'dolphin-dev'          = 'dolphin'
        'ryujinx-canary'       = 'ryujinx'
        'retroarch-nightly'    = 'retroarch'
        'psql'                 = 'postgresql'
        'pg_dump'              = 'postgresql'
        'mysqldump'            = 'mysql'
        'mongoexport'          = 'mongodb-database-tools'
        'mongoimport'          = 'mongodb-database-tools'
        'sqlite'               = 'sqlite3'
        'gitbutler-nightly'    = 'gitbutler'
        'balena'               = 'balena-cli'
        'pod'                  = 'cocoapods'
        'comfy'                = 'comfy-cli'
        'ng'                   = '@angular/cli'
        'brew'                 = 'homebrew'
        'choco'                = 'chocolatey'
        'node'                 = 'nodejs'
        'ssh'                  = 'openssh'
        'gm'                   = 'graphicsmagick'
        'convert'              = 'imagemagick'
        'xelatex'              = 'miktex'
        'luatex'               = 'miktex'
        'djvutxt'              = 'djvulibre'
        'djvups'               = 'djvulibre'
        'ddjvu'                = 'djvulibre'
    }

    $toolLower = $ToolName.ToLower().Trim()
    if ($aliases.ContainsKey($toolLower)) {
        return $aliases[$toolLower]
    }

    return $ToolName
}

<#
.SYNOPSIS
        Infers install hint tool type from a command name.

.DESCRIPTION
        Infers install hint tool type from a command name.

.PARAMETER CommandName
        Command name used to infer package-manager category.

.OUTPUTS
        System.String
#>
function global:Resolve-CommandInstallToolType {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$CommandName
    )

    switch -Regex ($CommandName.ToLower().Trim()) {
        '^(npm|pnpm|yarn|bun|npx)$' { return 'node-package' }
        '^(pip|pip3|uv|poetry|pipenv|hatch|pdm|rye|conda)$' { return 'python-package' }
        '^(python|python3)$' { return 'python-runtime' }
        '^(cargo|rustup)$' { return 'rust-package' }
        '^(go)$' { return 'go-package' }
        '^(gem|bundle)$' { return 'ruby-package' }
        '^(composer|php)$' { return 'php-package' }
        '^(dotnet|nuget)$' { return 'dotnet-package' }
        '^(mvn|gradle|ant)$' { return 'java-build-tool' }
        default { return 'generic' }
    }
}

<#
.SYNOPSIS
        Emits a missing-tool warning with inferred tool type for a command.

.DESCRIPTION
        Emits a missing-tool warning with inferred tool type for a command.

.PARAMETER CommandName
        Missing command that triggered the warning.

.PARAMETER Tool
        Optional display name override.

.PARAMETER DefaultInstallCommand
        Fallback install command when preference detection is unavailable.
#>
function global:Invoke-CommandMissingToolWarning {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$CommandName,

        [string]$Tool,

        [string]$DefaultInstallCommand
    )

    $splat = @{
        ToolName = $CommandName
        ToolType = (Resolve-CommandInstallToolType -CommandName $CommandName)
    }
    if ($Tool) { $splat['Tool'] = $Tool }
    if ($DefaultInstallCommand) { $splat['DefaultInstallCommand'] = $DefaultInstallCommand }

    if (Get-Command Invoke-MissingToolWarning -ErrorAction SilentlyContinue) {
        Invoke-MissingToolWarning @splat
    }
    elseif (Get-Command Write-MissingToolWarning -ErrorAction SilentlyContinue) {
        $hint = if ($DefaultInstallCommand) {
            "Install with: $DefaultInstallCommand"
        }
        else {
            "Install $CommandName"
        }
        Write-MissingToolWarning -Tool $(if ($Tool) { $Tool } else { $CommandName }) -InstallHint $hint
    }
    else {
        Write-Warning "$CommandName is not installed."
    }
}

<#
.SYNOPSIS
        Gets a platform-aware install hint for a tool.

.DESCRIPTION
        Gets a platform-aware install hint for a tool.

.PARAMETER ToolName
        Tool or command name to resolve.

.PARAMETER ToolType
        Package-manager category used by preference-aware hint resolution.

.PARAMETER InstallPackageName
        Optional package name override.

.OUTPUTS
        System.String
#>
function global:Get-PlatformInstallHint {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$ToolName,

        [ValidateSet('python-package', 'node-package', 'python-runtime', 'rust-package', 'go-package', 'java-build-tool', 'ruby-package', 'php-package', 'dotnet-package', 'dart-package', 'elixir-package', 'generic')]
        [string]$ToolType = 'generic',

        [string]$InstallPackageName
    )

    $packageName = if ($InstallPackageName) {
        $InstallPackageName
    }
    else {
        Resolve-InstallPackageName -ToolName $ToolName
    }

    if (Get-Command Get-PreferenceAwareInstallHint -ErrorAction SilentlyContinue) {
        return Get-PreferenceAwareInstallHint -ToolName $packageName -ToolType $ToolType
    }

    return "Install with: $(Get-SystemInstallCommand -ToolName $packageName)"
}

<#
.SYNOPSIS
        Gets a combined install hint for Docker or Podman container engines.

.DESCRIPTION
        Gets a combined install hint for Docker or Podman container engines.

.OUTPUTS
        System.String
#>
function global:Get-ContainerEngineInstallHint {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    if (-not (Get-Command Get-PlatformInstallHint -ErrorAction SilentlyContinue)) {
        $dockerCmd = Get-SystemInstallCommand -ToolName 'docker'
        $podmanCmd = Get-SystemInstallCommand -ToolName 'podman'
        return "Install with: $dockerCmd (or: $podmanCmd)"
    }

    $dockerCmd = ((Get-PlatformInstallHint -ToolName 'docker') -replace '^Install with: ', '')
    $podmanCmd = ((Get-PlatformInstallHint -ToolName 'podman') -replace '^Install with: ', '')
    return "Install with: $dockerCmd (or: $podmanCmd)"
}

<#
.SYNOPSIS
        Gets a platform-aware installation command string for container engines (without "Install with:" prefix).

.DESCRIPTION
        Gets a platform-aware installation command string for container engines (without "Install with:" prefix).

.OUTPUTS
        System.String
#>
function global:Get-ContainerInstallationCommand {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    if (Get-Command Get-ContainerEngineInstallHint -ErrorAction SilentlyContinue) {
        return ((Get-ContainerEngineInstallHint) -replace '^Install with: ', '')
    }

    $dockerCmd = Get-SystemInstallCommand -ToolName 'docker'
    $podmanCmd = Get-SystemInstallCommand -ToolName 'podman'
    return "$dockerCmd or $podmanCmd"
}

<#
.SYNOPSIS
        Emits a missing container engine warning with platform-aware install hints.

.DESCRIPTION
        Emits a missing container engine warning with platform-aware install hints.

.PARAMETER Tool
        Display name used in the warning message.
#>
function global:Invoke-ContainerEngineMissingWarning {
    [CmdletBinding()]
    param(
        [string]$Tool = 'docker/podman'
    )

    $hint = if (Get-Command Get-ContainerEngineInstallHint -ErrorAction SilentlyContinue) {
        Get-ContainerEngineInstallHint
    }
    elseif (Get-Command Get-PlatformInstallHint -ErrorAction SilentlyContinue) {
        Get-PlatformInstallHint -ToolName 'docker'
    }
    else {
        $dockerCmd = Get-SystemInstallCommand -ToolName 'docker'
        $podmanCmd = Get-SystemInstallCommand -ToolName 'podman'
        "Install with: $dockerCmd (or: $podmanCmd)"
    }

    if (Get-Command Write-MissingToolWarning -ErrorAction SilentlyContinue) {
        Write-MissingToolWarning -Tool $Tool -InstallHint $hint
    }
    else {
        Write-Warning "$Tool is not available. $hint"
    }
}

<#
.SYNOPSIS
    Emits a missing-tool warning for dangerzone with Docker requirement note.

.DESCRIPTION
    Writes a profile-standard missing-tool warning when dangerzone is unavailable,
    including Docker as an installation prerequisite.
#>
function global:Invoke-DangerzoneMissingWarning {
    [CmdletBinding()]
    param()

    $additionalHint = '(requires Docker)'
    $hint = if (Get-Command Get-PlatformInstallHint -ErrorAction SilentlyContinue) {
        Get-PlatformInstallHint -ToolName 'dangerzone'
    }
    elseif (Get-Command Get-PreferenceAwareInstallHint -ErrorAction SilentlyContinue) {
        Get-PreferenceAwareInstallHint -ToolName 'dangerzone' -ToolType 'generic'
    }
    else {
        $null
    }

    if ($hint -and $hint -match 'Docker') {
        $additionalHint = $null
    }

    if (Get-Command Invoke-MissingToolWarning -ErrorAction SilentlyContinue) {
        $splat = @{ ToolName = 'dangerzone'; Tool = 'dangerzone' }
        if ($additionalHint) { $splat['AdditionalHint'] = $additionalHint }
        Invoke-MissingToolWarning @splat
    }
    elseif (Get-Command Write-MissingToolWarning -ErrorAction SilentlyContinue) {
        if ($additionalHint -and $hint) {
            $hint += " $additionalHint"
        }
        Write-MissingToolWarning -Tool 'dangerzone' -InstallHint $hint
    }
    else {
        Write-Warning 'dangerzone is not installed.'
    }
}

function global:Get-ToolInstallationCommand {
    <#
.SYNOPSIS
        Returns a bare install command string for a tool.

.DESCRIPTION
        Returns a bare install command string for a tool.

.PARAMETER ToolName
        Tool or package name to resolve.

.OUTPUTS
        System.String
#>
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$ToolName
    )

    if (Get-Command Get-PlatformInstallHint -ErrorAction SilentlyContinue) {
        return ((Get-PlatformInstallHint -ToolName $ToolName) -replace '^Install with: ', '')
    }

    return Get-SystemInstallCommand -ToolName $ToolName
}

<#
.SYNOPSIS
        Builds a missing-tool error message for conversion CLI dependencies.

.DESCRIPTION
        Builds a missing-tool error message for conversion CLI dependencies.

.PARAMETER ToolName
        Missing conversion tool name.

.PARAMETER InstallPackageName
        Optional package name override.

.PARAMETER Context
        Optional subject phrase inserted before "is not available".

.PARAMETER AdditionalHint
        Optional trailing hint text.

.OUTPUTS
        System.String
#>
function global:Get-ConversionToolMissingMessage {
    [CmdletBinding()]
    [OutputType([string])]
    param(
        [Parameter(Mandatory)]
        [string]$ToolName,

        [string]$InstallPackageName,

        [string]$Context,

        [string]$AdditionalHint
    )

    $hint = if (Get-Command Get-PlatformInstallHint -ErrorAction SilentlyContinue) {
        $splat = @{ ToolName = $ToolName }
        if ($InstallPackageName) { $splat['InstallPackageName'] = $InstallPackageName }
        Get-PlatformInstallHint @splat
    }
    elseif (Get-Command Get-ToolInstallationCommand -ErrorAction SilentlyContinue) {
        "Install with: $(Get-ToolInstallationCommand -ToolName $ToolName)"
    }
    else {
        "Install with: $(Get-SystemInstallCommand -ToolName $ToolName)"
    }

    $subject = if ($Context) { $Context } else { "$ToolName command" }
    $message = "${subject} is not available. $hint"
    if ($AdditionalHint) {
        $message += " $AdditionalHint"
    }

    return $message
}

<#
.SYNOPSIS
    Builds a missing-tool error message when ImageMagick or GraphicsMagick is required.

.DESCRIPTION
    Returns a formatted error string when neither ImageMagick nor GraphicsMagick
    is available for image conversion operations.
#>
function global:Get-ImageConversionToolMissingMessage {
    [CmdletBinding()]
    [OutputType([string])]
    param()

    if (-not (Get-Command Get-PlatformInstallHint -ErrorAction SilentlyContinue)) {
        return 'ImageMagick or GraphicsMagick command not found. Install imagemagick or graphicsmagick via your platform package manager.'
    }

    $imHint = (Get-PlatformInstallHint -ToolName 'imagemagick') -replace '^Install with: ', ''
    $gmHint = (Get-PlatformInstallHint -ToolName 'graphicsmagick') -replace '^Install with: ', ''
    return "ImageMagick or GraphicsMagick command not found. ImageMagick: $imHint. GraphicsMagick: $gmHint."
}
