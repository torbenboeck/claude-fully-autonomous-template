### Python

**Requires:** Python 3.12 or newer.

**Bootstrap:**
```
python -m venv .venv
.venv\Scripts\Activate.ps1   # Windows
source .venv/bin/activate    # Unix
```

Create `pyproject.toml` skeleton:
```toml
[project]
name = "{{PROJECT_NAME}}"
version = "0.1.0"
requires-python = ">=3.12"
dependencies = []

[project.optional-dependencies]
dev = ["pytest", "ruff"]

[tool.ruff]
line-length = 100
target-version = "py312"

[tool.pytest.ini_options]
testpaths = ["tests"]
```

**Test command:** `pytest`

**Recommended dev dependencies (when needed):**
- `pytest` -- testing
- `ruff` -- linter + formatter (one tool, fast)
- `pyright` -- type-check if you use type hints seriously

**Conventions:**
- Source in `src/{{PROJECT_NAME_SNAKE}}/`, tests in `tests/`.
- **Naming**: `pyproject.toml` `[project].name = "{{PROJECT_NAME}}"` is the **distribution** name (kebab-case, used on PyPI / in `pip install`). The **import** package is `{{PROJECT_NAME_SNAKE}}` (snake_case, the folder under `src/`). Imports always use snake_case: `from {{PROJECT_NAME_SNAKE}} import foo` -- never the kebab form.
- Type hints everywhere; `from __future__ import annotations` at file top.
- `__init__.py` defines the public surface -- never import from deep paths.

**.gitignore additions:**
```
__pycache__/
*.pyc
*.pyo
.venv/
.pytest_cache/
.ruff_cache/
.mypy_cache/
.coverage
htmlcov/
dist/
*.egg-info/
```
