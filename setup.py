"""
Setup script for MB TopoFlow AI Python module
"""

import os
import sys
import pybind11
from pybind11.setup_helpers import Pybind11Extension, build_ext
from pybind11 import get_cmake_dir
from setuptools import setup, Extension
from setuptools.command.build_ext import build_ext as _build_ext

# ---------------------------------------------------------------------------
# Настройка
# ---------------------------------------------------------------------------

# Найти CUDA
CUDA_HOME = os.environ.get('CUDA_HOME', '/usr/local/cuda')
if not os.path.exists(CUDA_HOME):
    raise RuntimeError(f"CUDA not found at {CUDA_HOME}. Please set CUDA_HOME environment variable.")

# Найти pybind11
pybind11_include = pybind11.get_include()

# ---------------------------------------------------------------------------
# Настройка расширения
# ---------------------------------------------------------------------------

ext_modules = [
    Pybind11Extension(
        "topoflow_core",
        [
            "pybind_interface.cpp",
            "mesh_structures.cpp",
            "main_pipeline.cpp",
            "curvature_calculator.cu",
            "ricci_flow_engine.cu",
        ],
        include_dirs=[
            pybind11_include,
            os.path.join(CUDA_HOME, "include"),
            ".",  # Текущая директория
        ],
        libraries=["cusparse", "cublas", "cudart"],
        library_dirs=[
            os.path.join(CUDA_HOME, "lib64"),
        ],
        cxx_std=14,
        extra_compile_args={
            "cxx": [
                "-O3",
                "-march=native",
                "-mtune=native",
            ],
            "nvcc": [
                "-O3",
                "--use_fast_math",
                "--expt-relaxed-constexpr",
                "-arch=sm_75",  # Настройте под вашу архитектуру GPU
            ],
        },
    ),
]

# ---------------------------------------------------------------------------
# Кастомный build_ext для CUDA
# ---------------------------------------------------------------------------

class CustomBuildExt(_build_ext):
    """Custom build extension for CUDA support"""
    
    def build_extensions(self):
        self._check_cuda()
        super().build_extensions()
    
    def _check_cuda(self):
        """Check if CUDA is available"""
        cuda_home = CUDA_HOME
        if not os.path.exists(cuda_home):
            raise RuntimeError(f"CUDA not found at {cuda_home}")
        
        nvcc = os.path.join(cuda_home, "bin", "nvcc")
        if not os.path.exists(nvcc):
            raise RuntimeError(f"nvcc not found at {nvcc}")
        
        print(f"Using CUDA from {cuda_home}")

# ---------------------------------------------------------------------------
# Настройка пакета
# ---------------------------------------------------------------------------

setup(
    name="topoflow-core",
    version="1.0.0",
    author="MB AI Team",
    author_email="ai@megabyte.team",
    description="MB TopoFlow AI - High-performance mesh processing with Ricci Flow",
    long_description="""
# MB TopoFlow AI Core

High-performance mesh processing with Ricci Flow and topology repair.

## Features

- **CUDA-accelerated** sparse linear system solving
- **Robust mesh surgery** with geometric predicates
- **Zero-copy** data transfer between Python and C++
- **Automatic topology repair**
- **Python interface** with NumPy support

## Installation

```bash
pip install topoflow-core
```

## Quick Start

```python
import topoflow_core
import numpy as np

# Create a simple mesh
vertices = np.array([[0, 0, 0], [1, 0, 0], [0.5, 1, 0]], dtype=np.float32)
faces = np.array([[0, 1, 2]], dtype=np.int32)

# Process mesh
result = topoflow_core.quick_process(vertices, faces)

# Get results
processed_vertices = result.vertices
processed_faces = result.faces
```

## Requirements

- CUDA 11.0+
- Python 3.7+
- NumPy
- pybind11
    """,
    long_description_content_type="text/markdown",
    url="https://github.com/megabyte-ai/topoflow",
    ext_modules=ext_modules,
    cmdclass={"build_ext": CustomBuildExt},
    zip_safe=False,
    python_requires=">=3.7",
    install_requires=[
        "numpy>=1.19.0",
        "pybind11>=2.6.0",
    ],
    extras_require={
        "test": [
            "pytest>=6.0",
            "pytest-cov",
        ],
        "dev": [
            "pytest>=6.0",
            "pytest-cov",
            "black",
            "flake8",
            "mypy",
        ],
    },
    classifiers=[
        "Development Status :: 4 - Beta",
        "Intended Audience :: Developers",
        "Intended Audience :: Science/Research",
        "License :: OSI Approved :: MIT License",
        "Operating System :: OS Independent",
        "Programming Language :: C++",
        "Programming Language :: Python :: 3",
        "Programming Language :: Python :: 3.7",
        "Programming Language :: Python :: 3.8",
        "Programming Language :: Python :: 3.9",
        "Programming Language :: Python :: 3.10",
        "Programming Language :: Python :: 3.11",
        "Topic :: Scientific/Engineering :: Mathematics",
        "Topic :: Software Development :: Libraries :: Python Modules",
    ],
    keywords="mesh processing, ricci flow, cuda, computational geometry, topology",
    project_urls={
        "Bug Tracker": "https://github.com/megabyte-ai/topoflow/issues",
        "Documentation": "https://github.com/megabyte-ai/topoflow/wiki",
        "Source Code": "https://github.com/megabyte-ai/topoflow",
    },
)
