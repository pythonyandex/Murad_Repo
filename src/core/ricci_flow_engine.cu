// ricci_flow_engine.cu
// MB TopoFlow AI - Интеграция cuSPARSE для решения разреженных систем

#include "mesh_structures.h"
#include <cuda_runtime.h>
#include <cusparse.h>
#include <cublas_v2.h>
#include <vector>
#include <iostream>
#include <cmath>
#include <chrono>
#include <algorithm>

// ============================================================================
// СТРУКТУРА: Разреженная матрица в CSR формате
// ============================================================================

struct SparseMatrix {
    int rows, cols, nnz;
    
    // Host данные (CSR format)
    std::vector<float> h_values;       // Ненулевые значения
    std::vector<int> h_col_indices;    // Индексы столбцов
    std::vector<int> h_row_offsets;    // Смещения строк (size = rows+1)
    
    // Device данные
    float *d_values = nullptr;
    int *d_col_indices = nullptr;
    int *d_row_offsets = nullptr;
    
    SparseMatrix(int r, int c) : rows(r), cols(c), nnz(0) {
        h_row_offsets.resize(rows + 1, 0);
    }
    
    ~SparseMatrix() {
        free_device();
    }
    
    void upload_to_device() {
        if (d_values) return; // Уже загружено
        
        cudaMalloc(&d_values, nnz * sizeof(float));
        cudaMalloc(&d_col_indices, nnz * sizeof(int));
        cudaMalloc(&d_row_offsets, (rows + 1) * sizeof(int));
        
        cudaMemcpy(d_values, h_values.data(), nnz * sizeof(float), cudaMemcpyHostToDevice);
        cudaMemcpy(d_col_indices, h_col_indices.data(), nnz * sizeof(int), cudaMemcpyHostToDevice);
        cudaMemcpy(d_row_offsets, h_row_offsets.data(), (rows + 1) * sizeof(int), cudaMemcpyHostToDevice);
    }
    
    void free_device() {
        if (d_values) cudaFree(d_values);
        if (d_col_indices) cudaFree(d_col_indices);
        if (d_row_offsets) cudaFree(d_row_offsets);
        
        d_values = nullptr;
        d_col_indices = nullptr;
        d_row_offsets = nullptr;
    }
};

struct Vector {
    int size;
    std::vector<float> h_data;
    float *d_data = nullptr;
    
    Vector(int n) : size(n) {
        h_data.resize(n, 0.0f);
    }
    
    ~Vector() {
        if (d_data) cudaFree(d_data);
    }
    
    void upload_to_device() {
        if (!d_data) cudaMalloc(&d_data, size * sizeof(float));
        cudaMemcpy(d_data, h_data.data(), size * sizeof(float), cudaMemcpyHostToDevice);
    }
    
    void download_from_device() {
        if (d_data) {
            cudaMemcpy(h_data.data(), d_data, size * sizeof(float), cudaMemcpyDeviceToHost);
        }
    }
};

// ============================================================================
// ФУНКЦИЯ: Построение матрицы Лапласа-Бельтрами
// ============================================================================

void build_laplace_beltrami_matrix(const TriangleMesh& mesh, SparseMatrix& L) {
    int n = mesh.vertices.size();
    
    std::cout << "[Laplace-Beltrami] Building matrix for " << n << " vertices..." << std::endl;
    
    // Временное хранилище для построения матрицы
    std::vector<std::map<int, float>> rows(n);
    
    // Для каждой вершины
    for (int i = 0; i < n; i++) {
        auto neighbors = mesh.get_vertex_neighbors(i);
        auto faces = mesh.get_vertex_faces(i);
        
        Vec3 pos_i = mesh.vertices[i].position;
        float diagonal_sum = 0.0f;
        
        // Вычисление котангенсных весов
        for (int j : neighbors) {
            Vec3 pos_j = mesh.vertices[j].position;
            float cotan_sum = 0.0f;
            
            // Найти треугольники, содержащие ребро (i,j)
            for (int fid : faces) {
                const Face& face = mesh.faces[fid];
                
                // Проверка наличия соседа в грани
                bool has_j = false;
                int third = -1;
                
                for (int k = 0; k < 3; k++) {
                    if (face.v[k] == j) has_j = true;
                    else if (face.v[k] != i) third = face.v[k];
                }
                
                if (has_j && third >= 0) {
                    // Вычисление котангенса угла при третьей вершине
                    Vec3 pos_k = mesh.vertices[third].position;
                    Vec3 e1 = pos_i - pos_k;
                    Vec3 e2 = pos_j - pos_k;
                    
                    float dot_prod = e1.dot(e2);
                    float cross_len = e1.cross(e2).length();
                    
                    if (cross_len > 1e-10f) {
                        float cotan = dot_prod / cross_len;
                        cotan = std::max(-10.0f, std::min(cotan, 10.0f)); // Ограничение
                        cotan_sum += cotan;
                    }
                }
            }
            
            float weight = cotan_sum * 0.5f;
            if (std::isfinite(weight) && std::abs(weight) > 1e-10f) {
                rows[i][j] = weight;
                diagonal_sum += weight;
            }
        }
        
        // Диагональ: -sum(weights)
        rows[i][i] = -diagonal_sum;
    }
    
    // Конвертация в CSR формат
    L.h_values.clear();
    L.h_col_indices.clear();
    L.h_row_offsets[0] = 0;
    
    for (int i = 0; i < n; i++) {
        // Сортировка элементов строки по индексу столбца
        std::vector<std::pair<int, float>> row_elements;
        for (const auto& [col, val] : rows[i]) {
            row_elements.push_back({col, val});
        }
        std::sort(row_elements.begin(), row_elements.end());
        
        // Добавление в CSR структуру
        for (const auto& [col, val] : row_elements) {
            L.h_values.push_back(val);
            L.h_col_indices.push_back(col);
        }
        
        L.h_row_offsets[i + 1] = L.h_values.size();
    }
    
    L.nnz = L.h_values.size();
    
    std::cout << "[Laplace-Beltrami] Matrix: " << L.rows << "x" << L.cols 
              << ", NNZ=" << L.nnz << " (sparsity: " 
              << (1.0f - (float)L.nnz/(L.rows*L.cols)) * 100.0f << "%)" << std::endl;
}

// ============================================================================
// ФУНКЦИЯ: Решение разреженной системы с cuSPARSE (PCG)
// ============================================================================

bool solve_sparse_system(const SparseMatrix& A, const Vector& b, Vector& x,
                        int max_iter = 1000, float tol = 1e-6f) {
    
    std::cout << "\n[cuSPARSE PCG] Solving system Ax=b..." << std::endl;
    std::cout << "               System size: " << A.rows << std::endl;
    std::cout << "               NNZ: " << A.nnz << std::endl;
    
    // ════════════════════════════════════════════════════════════════════
    // ШАГ 1: Инициализация контекста cuSPARSE и cuBLAS
    // ════════════════════════════════════════════════════════════════════
    
    cusparseHandle_t cusparse_handle;
    cublasHandle_t cublas_handle;
    
    cusparseCreate(&cusparse_handle);
    cublasCreate(&cublas_handle);
    
    // ════════════════════════════════════════════════════════════════════
    // ШАГ 2: Загрузка данных на GPU
    // ════════════════════════════════════════════════════════════════════
    
    int n = A.rows;
    
    // Матрица A
    float *d_A_values, *d_x, *d_b, *d_r, *d_p, *d_Ap, *d_z;
    int *d_A_col_indices, *d_A_row_offsets;
    
    cudaMalloc(&d_A_values, A.nnz * sizeof(float));
    cudaMalloc(&d_A_col_indices, A.nnz * sizeof(int));
    cudaMalloc(&d_A_row_offsets, (n + 1) * sizeof(int));
    
    cudaMemcpy(d_A_values, A.h_values.data(), A.nnz * sizeof(float), cudaMemcpyHostToDevice);
    cudaMemcpy(d_A_col_indices, A.h_col_indices.data(), A.nnz * sizeof(int), cudaMemcpyHostToDevice);
    cudaMemcpy(d_A_row_offsets, A.h_row_offsets.data(), (n + 1) * sizeof(int), cudaMemcpyHostToDevice);
    
    // Векторы
    cudaMalloc(&d_x, n * sizeof(float));
    cudaMalloc(&d_b, n * sizeof(float));
    cudaMalloc(&d_r, n * sizeof(float));
    cudaMalloc(&d_p, n * sizeof(float));
    cudaMalloc(&d_Ap, n * sizeof(float));
    cudaMalloc(&d_z, n * sizeof(float));
    
    cudaMemcpy(d_b, b.h_data.data(), n * sizeof(float), cudaMemcpyHostToDevice);
    cudaMemcpy(d_x, x.h_data.data(), n * sizeof(float), cudaMemcpyHostToDevice);
    
    // ════════════════════════════════════════════════════════════════════
    // ШАГ 3: Создание дескрипторов cuSPARSE
    // ════════════════════════════════════════════════════════════════════
    
    cusparseSpMatDescr_t mat_A;
    cusparseDnVecDescr_t vec_x, vec_b, vec_r, vec_p, vec_Ap, vec_z;
    
    cusparseCreateCsr(&mat_A, n, n, A.nnz,
                     d_A_row_offsets, d_A_col_indices, d_A_values,
                     CUSPARSE_INDEX_32I, CUSPARSE_INDEX_32I,
                     CUSPARSE_INDEX_BASE_ZERO, CUDA_R_32F);
    
    cusparseCreateDnVec(&vec_x, n, d_x, CUDA_R_32F);
    cusparseCreateDnVec(&vec_b, n, d_b, CUDA_R_32F);
    cusparseCreateDnVec(&vec_r, n, d_r, CUDA_R_32F);
    cusparseCreateDnVec(&vec_p, n, d_p, CUDA_R_32F);
    cusparseCreateDnVec(&vec_Ap, n, d_Ap, CUDA_R_32F);
    cusparseCreateDnVec(&vec_z, n, d_z, CUDA_R_32F);
    
    // Буфер для SpMV
    void *d_spmv_buffer;
    size_t spmv_buffer_size;
    float alpha = 1.0f, beta = 0.0f;
    
    cusparseSpMV_bufferSize(cusparse_handle, CUSPARSE_OPERATION_NON_TRANSPOSE,
                           &alpha, mat_A, vec_x, &beta, vec_Ap,
                           CUDA_R_32F, CUSPARSE_SPMV_ALG_DEFAULT, &spmv_buffer_size);
    
    cudaMalloc(&d_spmv_buffer, spmv_buffer_size);
    
    // ════════════════════════════════════════════════════════════════════
    // ШАГ 4: Построение Incomplete Cholesky прекондиционера
    // ════════════════════════════════════════════════════════════════════
    
    std::cout << "[cuSPARSE PCG] Building Incomplete Cholesky preconditioner..." << std::endl;
    
    // Копирование матрицы для факторизации
    float *d_ic_values;
    cudaMalloc(&d_ic_values, A.nnz * sizeof(float));
    cudaMemcpy(d_ic_values, d_A_values, A.nnz * sizeof(float), cudaMemcpyDeviceToDevice);
    
    // Анализ и факторизация
    csric02Info_t ic_info;
    cusparseCreateCsric02Info(&ic_info);
    
    cusparseMatDescr_t mat_desc;
    cusparseCreateMatDescr(&mat_desc);
    cusparseSetMatType(mat_desc, CUSPARSE_MATRIX_TYPE_GENERAL);
    cusparseSetMatIndexBase(mat_desc, CUSPARSE_INDEX_BASE_ZERO);
    
    // Анализ структуры
    void *d_ic_buffer;
    size_t ic_buffer_size;
    cusparseScsric02_bufferSize(cusparse_handle, n, A.nnz,
                               mat_desc, d_ic_values, d_A_row_offsets,
                               d_A_col_indices, ic_info, &ic_buffer_size);
    cudaMalloc(&d_ic_buffer, ic_buffer_size);
    
    cusparseScsric02_analysis(cusparse_handle, n, A.nnz,
                             mat_desc, d_ic_values, d_A_row_offsets,
                             d_A_col_indices, ic_info,
                             CUSPARSE_SOLVE_POLICY_USE_LEVEL, d_ic_buffer);
    
    // Факторизация: A ≈ L * L^T
    cusparseScsric02(cusparse_handle, n, A.nnz,
                    mat_desc, d_ic_values, d_A_row_offsets,
                    d_A_col_indices, ic_info,
                    CUSPARSE_SOLVE_POLICY_USE_LEVEL, d_ic_buffer);
    
    // ════════════════════════════════════════════════════════════════════
    // ШАГ 5: Алгоритм PCG (Preconditioned Conjugate Gradient)
    // ════════════════════════════════════════════════════════════════════
    
    std::cout << "[PCG] Starting iterations..." << std::endl;
    
    // r = b - A*x
    alpha = 1.0f; beta = 0.0f;
    cusparseSpMV(cusparse_handle, CUSPARSE_OPERATION_NON_TRANSPOSE,
                &alpha, mat_A, vec_x, &beta, vec_Ap,
                CUDA_R_32F, CUSPARSE_SPMV_ALG_DEFAULT, d_spmv_buffer);
    
    // r = b - Ap
    alpha = 1.0f; beta = -1.0f;
    cublasSaxpby(cublas_handle, n, &alpha, d_b, 1, &beta, d_Ap, 1);
    cudaMemcpy(d_r, d_Ap, n * sizeof(float), cudaMemcpyDeviceToDevice);
    beta = -1.0f;
    cublasSaxpy(cublas_handle, n, &beta, d_Ap, 1, d_r, 1);
    
    // z = M^(-1) * r (применение прекондиционера)
    // Forward substitution: L * y = r
    cusparseMatDescr_t lower_tri_desc;
    cusparseCreateMatDescr(&lower_tri_desc);
    cusparseSetMatType(lower_tri_desc, CUSPARSE_MATRIX_TYPE_GENERAL);
    cusparseSetMatFillMode(lower_tri_desc, CUSPARSE_FILL_MODE_LOWER);
    cusparseSetMatDiagType(lower_tri_desc, CUSPARSE_DIAG_TYPE_NON_UNIT);
    
    cusparseScsrsv2_solve(cusparse_handle, CUSPARSE_OPERATION_NON_TRANSPOSE,
                         n, A.nnz, &alpha, lower_tri_desc, d_ic_values,
                         d_A_row_offsets, d_A_col_indices, ic_info, d_r, d_z,
                         CUSPARSE_SOLVE_POLICY_USE_LEVEL, d_ic_buffer);
    
    // Backward substitution: L^T * z = y
    cusparseSetMatFillMode(lower_tri_desc, CUSPARSE_FILL_MODE_UPPER);
    cudaMemcpy(d_r, d_z, n * sizeof(float), cudaMemcpyDeviceToDevice);
    
    cusparseScsrsv2_solve(cusparse_handle, CUSPARSE_OPERATION_TRANSPOSE,
                         n, A.nnz, &alpha, lower_tri_desc, d_ic_values,
                         d_A_row_offsets, d_A_col_indices, ic_info, d_r, d_z,
                         CUSPARSE_SOLVE_POLICY_USE_LEVEL, d_ic_buffer);
    
    // p = z
    cudaMemcpy(d_p, d_z, n * sizeof(float), cudaMemcpyDeviceToDevice);
    
    float rz_old, rz_new;
    cublasSdot(cublas_handle, n, d_r, 1, d_z, 1, &rz_old);
    
    float initial_residual = std::sqrt(rz_old);
    float residual_norm = initial_residual;
    
    std::cout << "[PCG] Initial residual: " << initial_residual << std::endl;
    
    bool converged = false;
    int iter;
    
    for (iter = 0; iter < max_iter; iter++) {
        // Ap = A * p
        alpha = 1.0f; beta = 0.0f;
        cusparseSpMV(cusparse_handle, CUSPARSE_OPERATION_NON_TRANSPOSE,
                    &alpha, mat_A, vec_p, &beta, vec_Ap,
                    CUDA_R_32F, CUSPARSE_SPMV_ALG_DEFAULT, d_spmv_buffer);
        
        // alpha = rz_old / (p^T * Ap)
        float pAp;
        cublasSdot(cublas_handle, n, d_p, 1, d_Ap, 1, &pAp);
        
        if (std::abs(pAp) < 1e-20f) {
            std::cerr << "[PCG] WARNING: pAp near zero" << std::endl;
            break;
        }
        
        alpha = rz_old / pAp;
        
        // x = x + alpha * p
        cublasSaxpy(cublas_handle, n, &alpha, d_p, 1, d_x, 1);
        
        // r = r - alpha * Ap
        float neg_alpha = -alpha;
        cublasSaxpy(cublas_handle, n, &neg_alpha, d_Ap, 1, d_r, 1);
        
        // Проверка сходимости
        cublasSdot(cublas_handle, n, d_r, 1, d_r, 1, &rz_new);
        residual_norm = std::sqrt(rz_new);
        
        if (iter % 50 == 0) {
            std::cout << "[PCG] Iter " << iter << ": residual = " << residual_norm
                      << " (relative: " << residual_norm / initial_residual << ")" << std::endl;
        }
        
        if (residual_norm < tol * initial_residual) {
            converged = true;
            std::cout << "[PCG] ✓ Converged in " << iter << " iterations" << std::endl;
            break;
        }
        
        // z = M^(-1) * r
        cudaMemcpy(d_r, d_z, n * sizeof(float), cudaMemcpyDeviceToDevice);
        cusparseScsrsv2_solve(cusparse_handle, CUSPARSE_OPERATION_NON_TRANSPOSE,
                             n, A.nnz, &alpha, lower_tri_desc, d_ic_values,
                             d_A_row_offsets, d_A_col_indices, ic_info, d_r, d_z,
                             CUSPARSE_SOLVE_POLICY_USE_LEVEL, d_ic_buffer);
        
        cudaMemcpy(d_r, d_z, n * sizeof(float), cudaMemcpyDeviceToDevice);
        cusparseScsrsv2_solve(cusparse_handle, CUSPARSE_OPERATION_TRANSPOSE,
                             n, A.nnz, &alpha, lower_tri_desc, d_ic_values,
                             d_A_row_offsets, d_A_col_indices, ic_info, d_r, d_z,
                             CUSPARSE_SOLVE_POLICY_USE_LEVEL, d_ic_buffer);
        
        // beta = rz_new / rz_old
        cublasSdot(cublas_handle, n, d_r, 1, d_z, 1, &rz_new);
        float beta = rz_new / rz_old;
        
        // p = z + beta * p
        cublasSscal(cublas_handle, n, &beta, d_p, 1);
        alpha = 1.0f;
        cublasSaxpy(cublas_handle, n, &alpha, d_z, 1, d_p, 1);
        
        rz_old = rz_new;
    }
    
    // ════════════════════════════════════════════════════════════════════
    // ШАГ 6: Копирование решения обратно
    // ════════════════════════════════════════════════════════════════════
    
    cudaMemcpy(x.h_data.data(), d_x, n * sizeof(float), cudaMemcpyDeviceToHost);
    
    std::cout << "[PCG] Final residual: " << residual_norm << std::endl;
    std::cout << "[PCG] Iterations: " << iter << std::endl;
    
    // ════════════════════════════════════════════════════════════════════
    // ШАГ 7: Очистка
    // ════════════════════════════════════════════════════════════════════
    
    cudaFree(d_A_values);
    cudaFree(d_A_col_indices);
    cudaFree(d_A_row_offsets);
    cudaFree(d_x);
    cudaFree(d_b);
    cudaFree(d_r);
    cudaFree(d_p);
    cudaFree(d_Ap);
    cudaFree(d_z);
    cudaFree(d_ic_values);
    cudaFree(d_ic_buffer);
    cudaFree(d_spmv_buffer);
    
    cusparseDestroySpMat(mat_A);
    cusparseDestroyDnVec(vec_x);
    cusparseDestroyDnVec(vec_b);
    cusparseDestroyDnVec(vec_r);
    cusparseDestroyDnVec(vec_p);
    cusparseDestroyDnVec(vec_Ap);
    cusparseDestroyDnVec(vec_z);
    
    cusparseDestroyCsric02Info(ic_info);
    cusparseDestroyMatDescr(mat_desc);
    cusparseDestroyMatDescr(lower_tri_desc);
    
    cusparseDestroy(cusparse_handle);
    cublasDestroy(cublas_handle);
    
    return converged;
}

// ============================================================================
// КЛАСС: Ricci Flow Engine с интеграцией cuSPARSE
// ============================================================================

class RicciFlowEngine {
private:
    TriangleMesh* mesh;
    RicciFlowParams params;
    
public:
    RicciFlowEngine(TriangleMesh* m, const RicciFlowParams& p) : mesh(m), params(p) {}
    
    // ════════════════════════════════════════════════════════════════════
    // ОСНОВНОЙ МЕТОД: Решение потока Риччи
    // ════════════════════════════════════════════════════════════════════
    
    RicciFlowResult solve() {
        std::cout << "\n=== Ricci Flow Solver ===" << std::endl;
        std::cout << "Max iterations: " << params.max_iterations << std::endl;
        std::cout << "Initial dt: " << params.initial_dt << std::endl;
        std::cout << "Tolerance: " << params.tolerance << std::endl;
        
        RicciFlowResult result;
        result.initial_energy = compute_energy();
        
        float dt = params.initial_dt;
        float prev_energy = result.initial_energy;
        
        for (int iter = 0; iter < params.max_iterations; iter++) {
            std::cout << "\n[Ricci Flow] Iteration " << (iter + 1) 
                      << "/" << params.max_iterations << std::endl;
            
            // Неявный шаг с решением системы через cuSPARSE
            implicit_step(dt);
            
            float current_energy = compute_energy();
            float energy_change = (prev_energy - current_energy) / prev_energy;
            
            std::cout << "  Energy: " << current_energy 
                      << " (change: " << energy_change * 100 << "%)" << std::endl;
            
            // Адаптивный шаг времени
            if (params.adaptive_timestep) {
                if (energy_change < 0.001f) {
                    dt *= 1.5f; // Увеличиваем шаг, если сходимся медленно
                    std::cout << "  Increased dt to " << dt << std::endl;
                } else if (energy_change > 0.1f) {
                    dt *= 0.7f; // Уменьшаем шаг, если сходимся слишком быстро
                    std::cout << "  Decreased dt to " << dt << std::endl;
                }
            }
            
            // Проверка сходимости
            if (std::abs(energy_change) < params.tolerance) {
                std::cout << "[Ricci Flow] ✓ Converged in " << (iter + 1) << " iterations" << std::endl;
                result.converged = true;
                result.iterations_performed = iter + 1;
                break;
            }
            
            prev_energy = current_energy;
        }
        
        result.final_energy = compute_energy();
        result.final_mesh = *mesh;
        
        return result;
    }
    
    // ════════════════════════════════════════════════════════════════════
    // НЕЯВНЫЙ ШАГ: (I - dt*L) x_new = x_old
    // ════════════════════════════════════════════════════════════════════
    
    void implicit_step(float dt) {
        int n = mesh->vertices.size();
        
        std::cout << "[Ricci Flow] Implicit step with dt=" << dt << std::endl;
        
        // Построение матрицы Лапласа
        SparseMatrix L(n, n);
        build_laplace_beltrami_matrix(*mesh, L);
        
        // Модификация: A = I - dt * L
        for (int i = 0; i < n; i++) {
            for (int idx = L.h_row_offsets[i]; idx < L.h_row_offsets[i+1]; idx++) {
                int j = L.h_col_indices[idx];
                
                if (i == j) {
                    L.h_values[idx] = 1.0f - dt * L.h_values[idx];
                } else {
                    L.h_values[idx] = -dt * L.h_values[idx];
                }
            }
        }
        
        // Решение для X, Y, Z координат
        for (int coord = 0; coord < 3; coord++) {
            Vector rhs(n), solution(n);
            
            // Правая часть: текущие координаты
            for (int i = 0; i < n; i++) {
                if (coord == 0) rhs.h_data[i] = mesh->vertices[i].position.x;
                else if (coord == 1) rhs.h_data[i] = mesh->vertices[i].position.y;
                else rhs.h_data[i] = mesh->vertices[i].position.z;
            }
            
            // Решение системы через cuSPARSE PCG
            bool success = solve_sparse_system(L, rhs, solution, 1000, 1e-6f);
            
            if (success) {
                // Обновление позиций
                for (int i = 0; i < n; i++) {
                    if (coord == 0) mesh->vertices[i].position.x = solution.h_data[i];
                    else if (coord == 1) mesh->vertices[i].position.y = solution.h_data[i];
                    else mesh->vertices[i].position.z = solution.h_data[i];
                }
            } else {
                std::cerr << "[Ricci Flow] WARNING: Failed to solve system for coordinate " << coord << std::endl;
            }
        }
        
        std::cout << "[Ricci Flow] ✓ Implicit step complete" << std::endl;
    }
    
    // ════════════════════════════════════════════════════════════════════
    // ВСПОМОГАТЕЛЬНЫЕ МЕТОДЫ
    // ════════════════════════════════════════════════════════════════════
    
    float compute_energy() const {
        float energy = 0.0f;
        
        // Энергия как сумма квадратов длин рёбер
        for (const Face& face : mesh->faces) {
            for (int i = 0; i < 3; i++) {
                int v1 = face.v[i];
                int v2 = face.v[(i + 1) % 3];
                
                Vec3 edge = mesh->vertices[v2].position - mesh->vertices[v1].position;
                energy += edge.length_squared();
            }
        }
        
        return energy;
    }
};

// ============================================================================
// ПАРАМЕТРЫ Ricci Flow
// ============================================================================

struct RicciFlowParams {
    int max_iterations = 100;
    float initial_dt = 0.01f;
    float tolerance = 1e-6f;
    bool adaptive_timestep = true;
    bool preserve_volume = true;
    int log_frequency = 10;
};

// ============================================================================
// РЕЗУЛЬТАТ RICCI FLOW
// ============================================================================

struct RicciFlowResult {
    TriangleMesh final_mesh;
    float initial_energy = 0.0f;
    float final_energy = 0.0f;
    int iterations_performed = 0;
    bool converged = false;
};
