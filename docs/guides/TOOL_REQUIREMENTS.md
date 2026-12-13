# Tool Requirements for Tests

This document lists all tools and packages required or recommended for running the PowerShell profile test suite.

> **See also:** [Testing Guide](TESTING.md) (running tests), [Test Stub
> Guide](TEST_VERIFICATION_MOCKING_GUIDE.md) (stubbing unavailable tools), [Testing
> Patterns](../examples/TESTING_PATTERNS.md). Full index: [Related Testing
> Documentation](TESTING.md#related-testing-documentation).

## Overview

The test suite uses a tool detection framework (`TestSupport/ToolDetection.ps1`) to gracefully handle missing
tools. Tests will skip with clear messages when optional tools are missing, and provide installation
recommendations.

### Package manifest files

Install lists live in plain-text manifests (checked by [check-missing-packages.ps1](../../scripts/utils/dependencies/check-missing-packages.ps1)):

| Manifest | Description |
| ---------- | ------------- |
| [requirements.txt](../../requirements.txt) | Python packages (`uv pip install -r requirements.txt`) |
| [requirements/scoop.txt](../../requirements/scoop.txt) | Windows Scoop packages |
| [requirements/linux.txt](../../requirements/linux.txt) | Linux packages (`apt`, `pacman`, `dnf` sections) |
| [package.json](../../package.json) | npm/pnpm conversion dependencies |
| [requirements/README.md](../../requirements/README.md) | PSD1 modular requirements + manifest overview |

Run `task check-missing-packages` (or `pnpm run check-missing-packages`) to see what is missing on your system.

## Tool Detection Framework

The framework provides several functions:

- **`Test-ToolAvailable`** - Checks if a command/tool is available in PATH
- **`Get-ToolRecommendations`** - Gets recommendations for common development tools
- **`Get-MissingTools`** - Gets list of missing tools from recommendations
- **`Show-ToolRecommendations`** - Displays tool recommendations in a formatted table

### Usage in Tests

```powershell
# Check tool availability with installation recommendation
$tool = Test-ToolAvailable -ToolName 'docker' -InstallCommand 'scoop install docker' -Silent
if (-not $tool.Available) {
    Set-ItResult -Skipped -Because "docker not available. Install with: $($tool.InstallCommand)"
    return
}

# Use the tool
docker --version | Should -Not -BeNullOrEmpty
```

## Required Tools

These tools are **required** for the test suite to run:

- **PowerShell** (pwsh) - PowerShell 7+ for cross-platform testing
- **Pester** - Test framework (automatically installed via module dependencies)
- **Git** - Version control (for some integration tests)

## Optional Tools

These tools are **optional** but enable additional test coverage:

### Container Tools

- **docker** - Container runtime
  - Install: `scoop install docker`
  - URL: <https://www.docker.com/get-started>
- **podman** - Alternative container runtime
  - Install: `scoop install podman`
  - URL: <https://podman.io/getting-started/installation>

### Infrastructure & Cloud Tools

- **kubectl** - Kubernetes command-line tool
  - Install: `scoop install kubectl`
  - URL: <https://kubernetes.io/docs/tasks/tools/>
- **terraform** - Infrastructure as code
  - Install: `scoop install terraform`
  - URL: <https://www.terraform.io/downloads>
- **aws** - AWS CLI
  - Install: `scoop install aws`
  - URL: <https://aws.amazon.com/cli/>
- **az** - Azure CLI
  - Install: `scoop install azure-cli`
  - URL: <https://docs.microsoft.com/en-us/cli/azure/install-azure-cli>
- **gcloud** - Google Cloud SDK
  - Install: `scoop install gcloud`
  - URL: <https://cloud.google.com/sdk/docs/install>

### Terminal & Prompt Tools

- **oh-my-posh** - Prompt framework
  - Install: `scoop install oh-my-posh`
  - URL: <https://ohmyposh.dev/docs/installation>
- **starship** - Cross-shell prompt
  - Install: `scoop install starship`
  - URL: <https://starship.rs/guide/#%F0%9F%9A%80-installation>

### Modern CLI Tools

- **bat** - Cat clone with syntax highlighting
  - Install: `scoop install bat`
  - URL: <https://github.com/sharkdp/bat>
- **fd** - Find alternative
  - Install: `scoop install fd`
  - URL: <https://github.com/sharkdp/fd>
- **http** - HTTP client (httpie)
  - Install: `scoop install httpie`
  - URL: <https://httpie.io/>
- **zoxide** - Smarter cd command
  - Install: `scoop install zoxide`
  - URL: <https://github.com/ajeetdsouza/zoxide>
- **delta** - Git diff viewer
  - Install: `scoop install delta`
  - URL: <https://github.com/dandavison/delta>
- **tldr** - Simplified man pages
  - Install: `scoop install tldr`
  - URL: <https://tldr.sh/>
- **procs** - Modern ps alternative
  - Install: `scoop install procs`
  - URL: <https://github.com/dalance/procs>
- **dust** - Disk usage analyzer
  - Install: `scoop install dust`
  - URL: <https://github.com/bootandy/dust>

### Development Tools

- **ssh** - Secure shell client
  - Install: `scoop install openssh`
  - URL: <https://www.openssh.com/>
- **ansible** - Configuration management
  - Install: `pip install ansible`
  - URL: <https://docs.ansible.com/ansible/latest/installation_guide/index.html>
- **gh** - GitHub CLI
  - Install: `scoop install gh`
  - URL: <https://cli.github.com/>
- **wsl** - Windows Subsystem for Linux
  - Install: `wsl --install`
  - URL: <https://docs.microsoft.com/en-us/windows/wsl/install>

### Package Managers

- **pnpm** - Fast, disk space efficient package manager
  - Install: `npm install -g pnpm`
  - URL: <https://pnpm.io/installation>
- **uv** - Fast Python package installer
  - Install: `pip install uv`
  - URL: <https://github.com/astral-sh/uv>

## Package Requirements

### Python Packages

Python packages are checked using `Test-PythonPackageAvailable` from `TestSupport/TestPythonHelpers.ps1`. The function supports both system Python and UV-managed installations.

**Scientific Data Packages:**

- **ion-python** - Amazon Ion format support
- **pyodbc** - ODBC database connectivity
- **dbfread** - DBF file reading
- **dbf** - DBF file manipulation
- **pyreadstat** - SPSS/Stata/SAS file reading
- **pandas** - Data analysis library
- **scipy** - Scientific computing
- **astropy** - Astronomy and astrophysics
- **pyarrow** - Apache Arrow support
- **delta-spark** - Delta Lake support
- **deltalake** - Delta Lake Python bindings
- **pyiceberg** - Apache Iceberg support
- **python-snappy** - Snappy compression
- **h5py** - HDF5 file format
- **netCDF4** - NetCDF file format
- **numpy** - Numerical computing

**Installation:**

```powershell
# From requirements.txt (recommended)
uv pip install -r requirements.txt
```

```bash
# Virtual environment (bash/zsh)
uv venv
source .venv/bin/activate
uv pip install -r requirements.txt
```

```fish
# Virtual environment (fish)
uv venv
source .venv/bin/activate.fish
uv pip install -r requirements.txt
```

```powershell
# Virtual environment (PowerShell on Windows)
uv venv
.venv\Scripts\Activate.ps1
uv pip install -r requirements.txt
```

### Scoop Packages (Windows)

Scoop packages are listed in [requirements/scoop.txt](../../requirements/scoop.txt) and checked using
`Test-ScoopPackageAvailable` from `TestSupport/TestScoopHelpers.ps1`. The function requires Scoop to be
installed.

### Linux System Packages

Linux packages are listed in [requirements/linux.txt](../../requirements/linux.txt) with separate sections for
**apt** (Debian/Ubuntu), **pacman** (Arch), and **dnf** (Fedora/RHEL).
[check-missing-packages.ps1](../../scripts/utils/dependencies/check-missing-packages.ps1) auto-detects the
package manager (or uses `$env:PS_SYSTEM_PACKAGE_MANAGER`) and checks the matching section via
`Test-LinuxSystemPackageAvailable`.

**Categories:**

- **CLI Tools:** bat, fd, http, zoxide, delta, tldr, procs, dust
- **Containers:** docker, podman
- **Document Formats:** pandoc, libreoffice
- **File/Data Tools:** jq, yq, rg (ripgrep)
- **Git Tools:** gh, git
- **Kubernetes/Cloud:** kubectl, terraform, aws, az, gcloud
- **Language Runtimes:** nodejs, python, go, rust
- **Compression Tools:** 7zip, unzip
- **Media Tools:** ffmpeg, imagemagick
- **LaTeX:** texlive, miktex

**Installation:**

```powershell
# Install Scoop first (if not installed)
Set-ExecutionPolicy RemoteSigned -Scope CurrentUser
irm get.scoop.sh | iex

# Install from requirements/scoop.txt (see file for full list)
Get-Content requirements/scoop.txt |
    Where-Object { $_ -notmatch '^\s*#' -and $_ -notmatch '^\s*$' } |
    ForEach-Object { scoop install $_ }
```

```bash
# Debian/Ubuntu (apt section in requirements/linux.txt)
sudo apt update && sudo apt install -y $(sed -n '/^# --- apt /,/^# --- pacman /p' requirements/linux.txt | grep -v '^#' | grep -v '^$')

# Arch / CachyOS (pacman section)
sudo pacman -S --needed $(sed -n '/^# --- pacman /,/^# --- dnf /p' requirements/linux.txt | grep -v '^#' | grep -v '^$')

# Fedora / RHEL (dnf section)
sudo dnf install -y $(sed -n '/^# --- dnf /,$p' requirements/linux.txt | grep -v '^#' | grep -v '^$')
```

### NPM Packages

NPM packages are checked using `Test-NpmPackageAvailable` from `TestSupport/TestNpmHelpers.ps1`. The function supports both npm and pnpm global installations.

**Common Packages:**

- **superjson** - JSON serialization
- **@msgpack/msgpack** - MessagePack support
- **bson** - BSON format support
- **cbor** - CBOR format support
- **qrcode** - QR code generation
- **jimp** - Image processing

**Installation:**

```powershell
# Using npm
npm install -g superjson @msgpack/msgpack bson cbor qrcode jimp

# Using pnpm
pnpm add -g superjson @msgpack/msgpack bson cbor qrcode jimp
```

## Test Patterns

### Pattern 1: Using Test-ToolAvailable

```powershell
It 'Tests docker functionality' {
    $docker = Test-ToolAvailable -ToolName 'docker' -InstallCommand 'scoop install docker' -Silent
    if (-not $docker.Available) {
        Set-ItResult -Skipped -Because "docker not available. Install with: $($docker.InstallCommand)"
        return
    }

    # Test docker functionality
    docker --version | Should -Not -BeNullOrEmpty
}
```

### Pattern 2: Using Set-TestCommandAvailabilityState

```powershell
It 'Tests function when tool is unavailable' {
    Set-TestCommandAvailabilityState -CommandName 'docker' -Available $false

    # Test that function handles missing tool gracefully
    { Get-DockerInfo } | Should -Not -Throw
}
```

For several tools at once, use `Mark-TestCommandsUnavailable -CommandNames @('docker', 'podman')`.

### Pattern 3: Using Package Helpers

```powershell
It 'Tests Python package functionality' {
    if (-not (Test-PythonPackageAvailable -PackageName 'pandas')) {
        Set-ItResult -Skipped -Because "pandas package not available. Install with: pip install pandas"
        return
    }

    # Test pandas functionality
    # ...
}
```

## Installation Scripts

### Quick Install

```powershell
# Report missing packages (reads all manifest files)
task check-missing-packages

# Python — see requirements.txt
uv pip install -r requirements.txt

# npm — see package.json or:
pnpm run install-js-global

# Windows Scoop — see requirements/scoop.txt
Get-Content requirements/scoop.txt |
    Where-Object { $_ -notmatch '^\s*#' -and $_ -notmatch '^\s*$' } |
    ForEach-Object { scoop install $_ }
```

### Check Missing Tools

```powershell
# In PowerShell, load TestSupport
. tests/TestSupport.ps1

# Get list of missing tools
$missing = Get-MissingTools
if ($missing) {
    Write-Host "Missing tools:"
    $missing | Format-Table Name, InstallCommand, InstallUrl
}

# Show all tool recommendations
Show-ToolRecommendations

# Show only missing tools
Show-ToolRecommendations -MissingOnly
```

## Test Coverage Impact

- **With all tools installed:** Full test coverage (599+ tests)
- **With minimal tools (PowerShell, Pester, Git):** Core tests pass (1,300+ test files)
- **With optional tools:** Additional integration tests enabled

Tests gracefully skip when tools are missing, so the test suite will always run successfully regardless of which tools are installed.

## Troubleshooting

### Tool Not Detected

1. Ensure the tool is in your PATH
2. Restart PowerShell after installing tools
3. Check tool availability: `Get-Command <tool-name> -ErrorAction SilentlyContinue`

### Package Not Detected

1. **Python packages:** Ensure Python/UV is in PATH and package is installed
2. **Scoop packages:** Ensure Scoop is installed and package is listed: `scoop list <package>`
3. **NPM packages:** Ensure Node.js is in PATH and package is globally installed

### Test Skipping Unexpectedly

Check the skip message - it will indicate which tool/package is missing and how to install it.

## Related Testing Documentation

| Guide | Purpose |
| ----- | ------- |
| [Testing Guide](TESTING.md) | **Primary** — structure, running tests, runner flags |
| [Tool Requirements](TOOL_REQUIREMENTS.md) | This doc — required and optional test tools |
| [Test Stub Guide](TEST_VERIFICATION_MOCKING_GUIDE.md) | Stub tools that are unavailable on your system |
| [Testing Patterns](../examples/TESTING_PATTERNS.md) | Code examples including tool-skip patterns |
| [Coverage Verification](VERIFY_COVERAGE.md) | `analyze-coverage.ps1` workflows |
| [Development Guide](DEVELOPMENT.md) | Setup, workflow, advanced runner features |
| [Contributing](../../CONTRIBUTING.md) | Validation workflow before commits |
