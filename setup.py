import sys
from setuptools import setup, Extension
from Cython.Build import cythonize

if sys.platform == "win32":
    compile_args = ["/std:c++17", "/O2"]
else:
    compile_args = ["-std=c++17", "-O3"]

extensions = [
    Extension(
        "kv_cache.kv_cache",  # Updated to look inside package namespaces
        sources=["src/kv_cache/kv_cache.pyx"],
        language="c++",
        extra_compile_args=compile_args,
    )
]

setup(
    ext_modules=cythonize(extensions, compiler_directives={'language_level': "3"})
)