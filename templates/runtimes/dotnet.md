### .NET

**Requires:** .NET 10 (LTS) or newer.

**Bootstrap:**
```
dotnet new gitignore
dotnet new sln -n {{PROJECT_NAME}}
```

Create `Directory.Build.props` at the repo root with:
```xml
<Project>
  <PropertyGroup>
    <TargetFramework>net10.0</TargetFramework>
    <Nullable>enable</Nullable>
    <TreatWarningsAsErrors>true</TreatWarningsAsErrors>
    <LangVersion>latest</LangVersion>
    <ImplicitUsings>enable</ImplicitUsings>
    <!-- SCA scanners (trivy et al.) resolve .NET dependencies through lockfiles.
         Without these, the scan finds nothing and reports clean. -->
    <RestorePackagesWithLockFile>true</RestorePackagesWithLockFile>
  </PropertyGroup>
</Project>
```

Commit the generated `packages.lock.json` files -- see `docs/security-scanning.md`.

Create `Directory.Packages.props` with `<ManagePackageVersionsCentrally>true</ManagePackageVersionsCentrally>` so package versions are pinned in one place.

**Test command:** `dotnet test`

**Recommended dev dependencies (when needed):**
- `xunit` + `Shouldly` + `NSubstitute` — test stack
- `Microsoft.Extensions.AI` — if LLM features
- `Serilog.AspNetCore` — if logging

**Conventions:**
- `src/<Project>.<Module>/` projects grouped by capability.
- `tests/<Project>.<Module>.Tests.Unit/` — one unit-test project per src project.
- `tests/<Project>.Tests.EndToEnd/` — single e2e project, kept small.
- File-scoped namespaces, primary constructors, records for value objects.

**.gitignore additions:**
```
bin/
obj/
*.user
.vs/
```
