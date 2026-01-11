// mesh_surgery.h
// MB TopoFlow AI - Надёжная топологическая хирургия с геометрическими предикатами

#ifndef MESH_SURGERY_H
#define MESH_SURGERY_H

#include "mesh_structures.h"
#include <vector>
#include <cmath>
#include <limits>
#include <algorithm>
#include <set>
#include <map>
#include <iostream>

// ============================================================================
// СТРУКТУРА: Edge (ребро)
// ============================================================================

struct Edge {
    int v1, v2;  // Индексы вершин
    
    Edge(int a, int b) : v1(a), v2(b) {
        if (v1 > v2) std::swap(v1, v2);  // Нормализация
    }
    
    bool operator==(const Edge& other) const {
        return (v1 == other.v1 && v2 == other.v2);
    }
    
    bool operator<(const Edge& other) const {
        return (v1 < other.v1) || (v1 == other.v1 && v2 < other.v2);
    }
};

// ============================================================================
// КЛАСС: Mesh Surgery Engine
// ============================================================================

class MeshSurgeryEngine {
private:
    TriangleMesh* mesh;
    
    // Статистика
    struct Stats {
        int attempted = 0;
        int succeeded = 0;
        int rejected_by_normal_check = 0;
        int rejected_by_volume_check = 0;
        int rejected_by_intersection_check = 0;
        int rejected_by_topology_check = 0;
        
        void print() const {
            std::cout << "\n[Surgery Stats]" << std::endl;
            std::cout << "  Attempted: " << attempted << std::endl;
            std::cout << "  Succeeded: " << succeeded << std::endl;
            std::cout << "  Rejected:" << std::endl;
            std::cout << "    Normal inversion: " << rejected_by_normal_check << std::endl;
            std::cout << "    Volume reduction: " << rejected_by_volume_check << std::endl;
            std::cout << "    Self-intersection: " << rejected_by_intersection_check << std::endl;
            std::cout << "    Topology violation: " << rejected_by_topology_check << std::endl;
            float success_rate = attempted > 0 ? (float)succeeded / attempted * 100.0f : 0.0f;
            std::cout << "  Success rate: " << success_rate << "%\n" << std::endl;
        }
    } stats;
    
public:
    MeshSurgeryEngine(TriangleMesh* m) : mesh(m) {}
    
    // ════════════════════════════════════════════════════════════════════
    // ФУНКЦИЯ: Проверка безопасности edge collapse
    // ════════════════════════════════════════════════════════════════════
    
    bool is_safe_to_collapse(Edge e) {
        stats.attempted++;
        
        int v1 = e.v1;
        int v2 = e.v2;
        
        // Базовая проверка индексов
        if (v1 < 0 || v1 >= (int)mesh->vertices.size() ||
            v2 < 0 || v2 >= (int)mesh->vertices.size()) {
            return false;
        }
        
        // Новая позиция после collapse: среднее
        Vec3 new_pos = (mesh->vertices[v1].position + mesh->vertices[v2].position) * 0.5f;
        
        // ────────────────────────────────────────────────────────────────
        // КРИТЕРИЙ 1: Проверка на инверсию нормалей
        // ────────────────────────────────────────────────────────────────
        
        if (!check_normal_preservation(v1, v2, new_pos)) {
            stats.rejected_by_normal_check++;
            return false;
        }
        
        // ────────────────────────────────────────────────────────────────
        // КРИТЕРИЙ 2: Проверка уменьшения объёма
        // ────────────────────────────────────────────────────────────────
        
        if (!check_volume_preservation(v1, v2, new_pos)) {
            stats.rejected_by_volume_check++;
            return false;
        }
        
        // ────────────────────────────────────────────────────────────────
        // КРИТЕРИЙ 3: Проверка самопересечения
        // ────────────────────────────────────────────────────────────────
        
        if (!check_no_self_intersection(v1, v2, new_pos)) {
            stats.rejected_by_intersection_check++;
            return false;
        }
        
        // ────────────────────────────────────────────────────────────────
        // КРИТЕРИЙ 4: Проверка топологической целостности
        // ────────────────────────────────────────────────────────────────
        
        if (!check_topology_preservation(v1, v2)) {
            stats.rejected_by_topology_check++;
            return false;
        }
        
        return true;  // ВСЕ ПРОВЕРКИ ПРОЙДЕНЫ
    }
    
    // ════════════════════════════════════════════════════════════════════
    // ФУНКЦИЯ: Выполнение edge collapse (с проверкой безопасности)
    // ════════════════════════════════════════════════════════════════════
    
    bool perform_edge_collapse(Edge e) {
        // Проверка безопасности
        if (!is_safe_to_collapse(e)) {
            return false;
        }
        
        int v1 = e.v1;
        int v2 = e.v2;
        
        Vec3 new_pos = (mesh->vertices[v1].position + mesh->vertices[v2].position) * 0.5f;
        
        // ────────────────────────────────────────────────────────────────
        // Выполнение операции collapse
        // ────────────────────────────────────────────────────────────────
        
        // 1. Найти грани, содержащие оба вершины (удаляются)
        std::vector<int> faces_to_remove;
        
        for (size_t i = 0; i < mesh->faces.size(); i++) {
            const Face& face = mesh->faces[i];
            bool has_v1 = false, has_v2 = false;
            
            for (int j = 0; j < 3; j++) {
                if (face.v[j] == v1) has_v1 = true;
                if (face.v[j] == v2) has_v2 = true;
            }
            
            if (has_v1 && has_v2) {
                faces_to_remove.push_back(i);
            }
        }
        
        // 2. Заменить v2 на v1 во всех гранях
        for (Face& face : mesh->faces) {
            for (int j = 0; j < 3; j++) {
                if (face.v[j] == v2) {
                    face.v[j] = v1;
                }
            }
        }
        
        // 3. Удалить вырожденные грани (в обратном порядке)
        std::sort(faces_to_remove.rbegin(), faces_to_remove.rend());
        for (int idx : faces_to_remove) {
            mesh->faces.erase(mesh->faces.begin() + idx);
        }
        
        // 4. Обновить позицию v1
        mesh->vertices[v1].position = new_pos;
        
        // 5. Пометить v2 как неиспользуемую
        mesh->vertices[v2].id = -1;
        
        stats.succeeded++;
        return true;
    }
    
    // ════════════════════════════════════════════════════════════════════
    // РЕМОНТ СЕТКИ: Автоматическое удаление дефектов
    // ════════════════════════════════════════════════════════════════════
    
    void repair_mesh(const std::vector<Defect>& defects) {
        std::cout << "[Mesh Surgery] Starting repair of " << defects.size() << " defects" << std::endl;
        
        // 1. Ремонт дыр
        for (const Defect& defect : defects) {
            if (defect.type == DefectType::HOLE) {
                fill_hole(defect);
            }
        }
        
        // 2. Удаление вырожденных рёбер
        remove_degenerate_edges();
        
        // 3. Удаление вырожденных вершин
        remove_unused_vertices();
        
        print_statistics();
    }
    
    // ════════════════════════════════════════════════════════════════════
    // ЗАПОЛНЕНИЕ ДЫР
    // ════════════════════════════════════════════════════════════════════
    
    void fill_hole(const Defect& hole) {
        std::cout << "[Hole Filling] Filling hole with " << hole.boundary_vertices.size() 
                  << " boundary vertices" << std::endl;
        
        if (hole.boundary_vertices.size() < 3) return;
        
        // Триангуляция границы (наивная, но рабочая)
        std::vector<int> boundary = hole.boundary_vertices;
        
        while (boundary.size() > 2) {
            // Найти угол < 180° для триангуляции
            bool found = false;
            
            for (size_t i = 0; i < boundary.size(); i++) {
                int prev = boundary[(i - 1 + boundary.size()) % boundary.size()];
                int curr = boundary[i];
                int next = boundary[(i + 1) % boundary.size()];
                
                Vec3 p0 = mesh->vertices[prev].position;
                Vec3 p1 = mesh->vertices[curr].position;
                Vec3 p2 = mesh->vertices[next].position;
                
                // Проверка, что угол < 180°
                Vec3 v1 = p0 - p1;
                Vec3 v2 = p2 - p1;
                
                if (v1.dot(v2) > 0) { // Острый угол
                    // Создать новую грань
                    Face new_face(prev, curr, next, mesh->faces.size());
                    mesh->faces.push_back(new_face);
                    
                    // Удалить вершину из границы
                    boundary.erase(boundary.begin() + i);
                    found = true;
                    break;
                }
            }
            
            if (!found) break;
        }
    }
    
    // ════════════════════════════════════════════════════════════════════
    // УДАЛЕНИЕ ВЫРОЖДЕННЫХ РЁБЕР
    // ════════════════════════════════════════════════════════════════════
    
    void remove_degenerate_edges() {
        std::vector<Edge> edges_to_collapse;
        
        // Найти короткие рёбра
        for (const Face& face : mesh->faces) {
            for (int i = 0; i < 3; i++) {
                int v1 = face.v[i];
                int v2 = face.v[(i + 1) % 3];
                
                Vec3 pos1 = mesh->vertices[v1].position;
                Vec3 pos2 = mesh->vertices[v2].position;
                float length = (pos2 - pos1).length();
                
                if (length < 0.001f) { // Очень короткое ребро
                    edges_to_collapse.push_back(Edge(v1, v2));
                }
            }
        }
        
        std::cout << "[Degenerate Edges] Found " << edges_to_collapse.size() 
                  << " degenerate edges" << std::endl;
        
        // Выполнение collapse с проверкой безопасности
        for (const Edge& e : edges_to_collapse) {
            perform_edge_collapse(e);
        }
    }
    
    // ════════════════════════════════════════════════════════════════════
    // УДАЛЕНИЕ НЕИСПОЛЬЗУЕМЫХ ВЕРШИН
    // ════════════════════════════════════════════════════════════════════
    
    void remove_unused_vertices() {
        std::vector<bool> used(mesh->vertices.size(), false);
        
        // Отметить используемые вершины
        for (const Face& face : mesh->faces) {
            for (int i = 0; i < 3; i++) {
                if (face.v[i] >= 0 && face.v[i] < (int)mesh->vertices.size()) {
                    used[face.v[i]] = true;
                }
            }
        }
        
        // Создать карту переиндексации
        std::vector<int> new_index(mesh->vertices.size(), -1);
        int current_index = 0;
        
        for (size_t i = 0; i < mesh->vertices.size(); i++) {
            if (used[i]) {
                new_index[i] = current_index++;
            }
        }
        
        // Обновить индексы в гранях
        for (Face& face : mesh->faces) {
            for (int i = 0; i < 3; i++) {
                face.v[i] = new_index[face.v[i]];
            }
        }
        
        // Создать новый список вершин
        std::vector<Vertex> new_vertices;
        for (size_t i = 0; i < mesh->vertices.size(); i++) {
            if (used[i]) {
                Vertex v = mesh->vertices[i];
                v.id = new_index[i];
                new_vertices.push_back(v);
            }
        }
        
        int removed = mesh->vertices.size() - new_vertices.size();
        if (removed > 0) {
            std::cout << "[Unused Vertices] Removed " << removed << " unused vertices" << std::endl;
        }
        
        mesh->vertices = new_vertices;
    }
    
    void print_statistics() const {
        stats.print();
    }
    
private:
    // ════════════════════════════════════════════════════════════════════
    // ПРЕДИКАТ 1: Проверка сохранения ориентации нормалей
    // ════════════════════════════════════════════════════════════════════
    
    bool check_normal_preservation(int v1, int v2, const Vec3& new_pos) {
        // Получаем грани, инцидентные v1 (но не содержащие v2)
        auto faces_v1 = mesh->get_vertex_faces(v1);
        
        for (int fid : faces_v1) {
            const Face& face = mesh->faces[fid];
            
            // Пропускаем грани, содержащие v2 (они будут удалены)
            bool contains_v2 = false;
            for (int j = 0; j < 3; j++) {
                if (face.v[j] == v2) {
                    contains_v2 = true;
                    break;
                }
            }
            
            if (contains_v2) continue;
            
            // Вычисляем нормаль ДО операции
            Vec3 normal_before = compute_face_normal(fid);
            
            // Вычисляем нормаль ПОСЛЕ операции (с новой позицией v1)
            Vec3 normal_after = compute_face_normal_after_move(fid, v1, new_pos);
            
            // Проверка: нормали должны смотреть в одну сторону
            float dot = normal_before.dot(normal_after);
            
            if (dot < 0.5f) {  // Угол > 60° → инверсия
                return false;
            }
        }
        
        return true;
    }
    
    // ════════════════════════════════════════════════════════════════════
    // ПРЕДИКАТ 2: Проверка сохранения объёма
    // ════════════════════════════════════════════════════════════════════
    
    bool check_volume_preservation(int v1, int v2, const Vec3& new_pos) {
        // Вычисляем signed volume до операции
        float volume_before = compute_local_volume(v1);
        
        // Временно меняем позицию для вычисления нового объёма
        Vec3 original_pos = mesh->vertices[v1].position;
        mesh->vertices[v1].position = new_pos;
        
        float volume_after = compute_local_volume(v1);
        
        // Восстанавливаем
        mesh->vertices[v1].position = original_pos;
        
        // Проверка: объём не должен уменьшаться более чем на 10%
        if (volume_before > 1e-10f) {
            float ratio = volume_after / volume_before;
            
            if (ratio < 0.9f) {
                return false;  // ОБЪЁМ СЛИШКОМ УМЕНЬШАЕТСЯ
            }
        }
        
        return true;
    }
    
    // ════════════════════════════════════════════════════════════════════
    // ПРЕДИКАТ 3: Проверка самопересечения (локальная)
    // ════════════════════════════════════════════════════════════════════
    
    bool check_no_self_intersection(int v1, int v2, const Vec3& new_pos) {
        // Получаем грани в 2-кольце вокруг v1
        auto neighborhood = get_face_neighborhood(v1, 2);
        
        // Получаем грани, которые будут модифицированы
        auto modified_faces = mesh->get_vertex_faces(v1);
        
        // Временно обновляем позицию
        Vec3 original_pos = mesh->vertices[v1].position;
        mesh->vertices[v1].position = new_pos;
        
        // Проверка каждой модифицированной грани
        for (int fid : modified_faces) {
            const Face& modified_face = mesh->faces[fid];
            
            // Пропускаем грани с v2
            bool contains_v2 = false;
            for (int j = 0; j < 3; j++) {
                if (modified_face.v[j] == v2) {
                    contains_v2 = true;
                    break;
                }
            }
            
            if (contains_v2) continue;
            
            // Проверка пересечения с окрестностью
            for (int neighbor_fid : neighborhood) {
                if (neighbor_fid == fid) continue;
                
                // Проверка, что грани не соседние
                if (are_adjacent_faces(fid, neighbor_fid)) continue;
                
                // Triangle-triangle intersection test
                if (triangles_intersect(fid, neighbor_fid)) {
                    mesh->vertices[v1].position = original_pos;
                    return false;  // САМОПЕРЕСЕЧЕНИЕ
                }
            }
        }
        
        // Восстанавливаем
        mesh->vertices[v1].position = original_pos;
        
        return true;
    }
    
    // ════════════════════════════════════════════════════════════════════
    // ПРЕДИКАТ 4: Проверка топологической целостности
    // ════════════════════════════════════════════════════════════════════
    
    bool check_topology_preservation(int v1, int v2) {
        // Получаем соседей v1 и v2
        auto neighbors_v1 = mesh->get_vertex_neighbors(v1);
        auto neighbors_v2 = mesh->get_vertex_neighbors(v2);
        
        // Объединённое множество соседей после collapse
        std::set<int> combined_neighbors;
        
        for (int n : neighbors_v1) {
            if (n != v2) combined_neighbors.insert(n);
        }
        for (int n : neighbors_v2) {
            if (n != v1) combined_neighbors.insert(n);
        }
        
        // Проверка: не должно быть слишком много общих соседей
        // (иначе возможно создание невалидной топологии)
        int common_neighbors = 0;
        for (int n : neighbors_v1) {
            if (std::find(neighbors_v2.begin(), neighbors_v2.end(), n) != neighbors_v2.end()) {
                common_neighbors++;
            }
        }
        
        // Если более 2 общих соседей - потенциальная проблема
        if (common_neighbors > 2) {
            return false;
        }
        
        return true;
    }
    
    // ════════════════════════════════════════════════════════════════════
    // ВСПОМОГАТЕЛЬНЫЕ ФУНКЦИИ
    // ════════════════════════════════════════════════════════════════════
    
    Vec3 compute_face_normal(int fid) const {
        const Face& face = mesh->faces[fid];
        Vec3 v0 = mesh->vertices[face.v[0]].position;
        Vec3 v1 = mesh->vertices[face.v[1]].position;
        Vec3 v2 = mesh->vertices[face.v[2]].position;
        
        Vec3 edge1 = v1 - v0;
        Vec3 edge2 = v2 - v0;
        
        return edge1.cross(edge2).normalized();
    }
    
    Vec3 compute_face_normal_after_move(int fid, int vertex_id, const Vec3& new_pos) const {
        const Face& face = mesh->faces[fid];
        
        Vec3 positions[3];
        for (int i = 0; i < 3; i++) {
            positions[i] = (face.v[i] == vertex_id) ? new_pos : mesh->vertices[face.v[i]].position;
        }
        
        Vec3 edge1 = positions[1] - positions[0];
        Vec3 edge2 = positions[2] - positions[0];
        
        return edge1.cross(edge2).normalized();
    }
    
    float compute_local_volume(int vertex_id) const {
        // Signed volume тетраэдров (origin, face)
        auto faces = mesh->get_vertex_faces(vertex_id);
        float total_volume = 0.0f;
        
        for (int fid : faces) {
            const Face& face = mesh->faces[fid];
            Vec3 v0 = mesh->vertices[face.v[0]].position;
            Vec3 v1 = mesh->vertices[face.v[1]].position;
            Vec3 v2 = mesh->vertices[face.v[2]].position;
            
            total_volume += v0.dot(v1.cross(v2)) / 6.0f;
        }
        
        return std::abs(total_volume);
    }
    
    std::vector<int> get_face_neighborhood(int vertex_id, int ring_size) const {
        std::set<int> visited_faces;
        std::set<int> visited_vertices;
        std::set<int> current_ring;
        
        current_ring.insert(vertex_id);
        visited_vertices.insert(vertex_id);
        
        for (int ring = 0; ring < ring_size; ring++) {
            std::set<int> next_ring;
            
            for (int vid : current_ring) {
                auto faces = mesh->get_vertex_faces(vid);
                visited_faces.insert(faces.begin(), faces.end());
                
                auto neighbors = mesh->get_vertex_neighbors(vid);
                for (int neighbor : neighbors) {
                    if (!visited_vertices.count(neighbor)) {
                        next_ring.insert(neighbor);
                        visited_vertices.insert(neighbor);
                    }
                }
            }
            
            current_ring = next_ring;
        }
        
        return std::vector<int>(visited_faces.begin(), visited_faces.end());
    }
    
    bool are_adjacent_faces(int fid1, int fid2) const {
        const Face& f1 = mesh->faces[fid1];
        const Face& f2 = mesh->faces[fid2];
        
        int shared = 0;
        for (int i = 0; i < 3; i++) {
            for (int j = 0; j < 3; j++) {
                if (f1.v[i] == f2.v[j]) shared++;
            }
        }
        
        return shared >= 2;  // Разделяют ребро
    }
    
    bool triangles_intersect(int fid1, int fid2) const {
        const Face& f1 = mesh->faces[fid1];
        const Face& f2 = mesh->faces[fid2];
        
        Vec3 t1[3] = {
            mesh->vertices[f1.v[0]].position,
            mesh->vertices[f1.v[1]].position,
            mesh->vertices[f1.v[2]].position
        };
        
        Vec3 t2[3] = {
            mesh->vertices[f2.v[0]].position,
            mesh->vertices[f2.v[1]].position,
            mesh->vertices[f2.v[2]].position
        };
        
        // 1. AABB test
        Vec3 min1 = t1[0], max1 = t1[0];
        Vec3 min2 = t2[0], max2 = t2[0];
        
        for (int i = 1; i < 3; i++) {
            min1.x = std::min(min1.x, t1[i].x);
            min1.y = std::min(min1.y, t1[i].y);
            min1.z = std::min(min1.z, t1[i].z);
            max1.x = std::max(max1.x, t1[i].x);
            max1.y = std::max(max1.y, t1[i].y);
            max1.z = std::max(max1.z, t1[i].z);
            
            min2.x = std::min(min2.x, t2[i].x);
            min2.y = std::min(min2.y, t2[i].y);
            min2.z = std::min(min2.z, t2[i].z);
            max2.x = std::max(max2.x, t2[i].x);
            max2.y = std::max(max2.y, t2[i].y);
            max2.z = std::max(max2.z, t2[i].z);
        }
        
        bool aabb_overlap = !(max1.x < min2.x || min1.x > max2.x ||
                             max1.y < min2.y || min1.y > max2.y ||
                             max1.z < min2.z || min1.z > max2.z);
        
        if (!aabb_overlap) return false;
        
        // 2. Planar separation test
        Vec3 n1 = (t1[1] - t1[0]).cross(t1[2] - t1[0]).normalized();
        float d1 = n1.dot(t1[0]);
        
        float dist20 = n1.dot(t2[0]) - d1;
        float dist21 = n1.dot(t2[1]) - d1;
        float dist22 = n1.dot(t2[2]) - d1;
        
        if ((dist20 > 0 && dist21 > 0 && dist22 > 0) ||
            (dist20 < 0 && dist21 < 0 && dist22 < 0)) {
            return false;
        }
        
        // Симметричная проверка
        Vec3 n2 = (t2[1] - t2[0]).cross(t2[2] - t2[0]).normalized();
        float d2 = n2.dot(t2[0]);
        
        float dist10 = n2.dot(t1[0]) - d2;
        float dist11 = n2.dot(t1[1]) - d2;
        float dist12 = n2.dot(t1[2]) - d2;
        
        if ((dist10 > 0 && dist11 > 0 && dist12 > 0) ||
            (dist10 < 0 && dist11 < 0 && dist12 < 0)) {
            return false;
        }
        
        // Если дошли сюда — возможно пересечение
        return true;
    }
};

#endif // MESH_SURGERY_H
