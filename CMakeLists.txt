cmake_minimum_required(VERSION 3.18)
project(TopoFlowIntegration LANGUAGES CXX CUDA)

set(CMAKE_CXX_STANDARD 14)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CUDA_STANDARD 14)
set(CMAKE_CUDA_STANDARD_REQUIRED ON)

# -----------------------------------------------------------------------
# Настройка CUDA
# -----------------------------------------------------------------------
enable_language(CUDA)

# Найти CUDA
find_package(CUDA REQUIRED)

# Настройка флагов компиляции CUDA
set(CMAKE_CUDA_FLAGS "${CMAKE_CUDA_FLAGS} -O3")
set(CMAKE_CUDA_FLAGS "${CMAKE_CUDA_FLAGS} --expt-relaxed-constexpr")
set(CMAKE_CUDA_FLAGS "${CMAKE_CUDA_FLAGS} --use_fast_math")

# Архитектура GPU (настройте под вашу GPU)
set(CMAKE_CUDA_ARCHITECTURES 75 86 89)  # Turing, Ampere, Ada Lovelace

# -----------------------------------------------------------------------
# Настройка cuSPARSE и cuBLAS
# -----------------------------------------------------------------------
find_package(CUDA REQUIRED)

# Добавить библиотеки CUDA
cuda_add_library(cusparse STATIC IMPORTED)
set_target_properties(cusparse PROPERTIES IMPORTED_LOCATION ${CUDA_cusparse_LIBRARY})

cuda_add_library(cublas STATIC IMPORTED)
set_target_properties(cublas PROPERTIES IMPORTED_LOCATION ${CUDA_cublas_LIBRARY})

# -----------------------------------------------------------------------
# Основной исполняемый файл
# -----------------------------------------------------------------------
cuda_add_executable(topoflow
    main_pipeline.cpp
    mesh_structures.cpp
    curvature_calculator.cu
    ricci_flow_engine.cu
)

# Линковка библиотек
target_link_libraries(topoflow
    ${CUDA_LIBRARIES}
    ${CUDA_cusparse_LIBRARY}
    ${CUDA_cublas_LIBRARY}
)

# Настройка include директорий
target_include_directories(topoflow PRIVATE
    ${CUDA_INCLUDE_DIRS}
    ${CMAKE_CURRENT_SOURCE_DIR}
)

# -----------------------------------------------------------------------
# Python модуль (опционально)
# -----------------------------------------------------------------------
option(BUILD_PYTHON_MODULE "Build Python module with pybind11" ON)

if(BUILD_PYTHON_MODULE)
    # Найти Python
    find_package(Python3 COMPONENTS Interpreter Development REQUIRED)
    
    # Найти pybind11
    find_package(pybind11 CONFIG)
    
    if(pybind11_FOUND)
        message(STATUS "Building Python module with pybind11")
        
        # Создание Python модуля
        pybind11_add_module(topoflow_core pybind_interface.cpp)
        
        # Настройка цели
        target_compile_definitions(topoflow_core PRIVATE VERSION_INFO=${EXAMPLE_VERSION_INFO})
        
        # Линковка CUDA библиотек
        target_link_libraries(topoflow_core PRIVATE
            ${CUDA_cusparse_LIBRARY}
            ${CUDA_cublas_LIBRARY}
        )
        
        # Настройка include директорий
        target_include_directories(topoflow_core PRIVATE
            ${CMAKE_CURRENT_SOURCE_DIR}
        )
        
        # Установка
        install(TARGETS topoflow_core DESTINATION .)
        
    else()
        message(WARNING "pybind11 not found, skipping Python module build")
    endif()
endif()

# -----------------------------------------------------------------------
# Установка
# -----------------------------------------------------------------------
install(TARGETS topoflow DESTINATION bin)

# -----------------------------------------------------------------------
# Тесты (опционально)
# -----------------------------------------------------------------------
enable_testing()

# Базовый тест
add_test(NAME basic_test COMMAND topoflow ${CMAKE_CURRENT_SOURCE_DIR}/test_data/cube.obj ${CMAKE_CURRENT_BINARY_DIR}/output.obj)

# -----------------------------------------------------------------------
# Вывод информации
# -----------------------------------------------------------------------
message(STATUS "")
message(STATUS "TopoFlow Integration Configuration:")
message(STATUS "  CUDA: ${CUDA_VERSION}")
message(STATUS "  CUDA Architecture: ${CMAKE_CUDA_ARCHITECTURES}")
message(STATUS "  cuSPARSE: ${CUDA_cusparse_LIBRARY}")
message(STATUS "  cuBLAS: ${CUDA_cublas_LIBRARY}")
message(STATUS "  Python Module: ${BUILD_PYTHON_MODULE}")
message(STATUS "  C++ Standard: ${CMAKE_CXX_STANDARD}")
message(STATUS "")
