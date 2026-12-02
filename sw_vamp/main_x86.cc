#include <cstddef>
#include <cerrno>
#include <malloc.h>

#ifdef __riscv
extern "C" int posix_memalign(void** memptr, size_t alignment, size_t size) {
    if (!memptr) return EINVAL;
    void* p = memalign(alignment, size);
    if (!p) return ENOMEM;
    *memptr = p;
    return 0;
}
#endif

#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <memory>
#include <array>
#include <vamp/vector.hh>
#include <vamp/robots/ur5.hh>
#include <vamp/collision/environment.hh>
#include <vamp/collision/factory.hh>
#include <vamp/planning/rrtc.hh>
#include <vamp/random/halton.hh>
#include "ur5_test_data.h"

#ifdef __riscv
extern "C" uint64_t get_system_cycles();
extern "C" void *aligned_alloc(size_t alignment, size_t size) {
    void *ptr = nullptr;
    if (alignment < sizeof(void *)) alignment = sizeof(void *);
    return posix_memalign(&ptr, alignment, size) == 0 ? ptr : nullptr;
}
#include <sys/time.h>
extern "C" int _gettimeofday(struct timeval *tv, void *tz) {
    (void)tz;
    if (tv) { uint64_t c = get_system_cycles(); tv->tv_sec = c / 75000000ULL; tv->tv_usec = (c % 75000000ULL) / 75ULL; }
    return 0;
}
#else
#include <chrono>
static uint64_t get_system_cycles() {
    return std::chrono::duration_cast<std::chrono::nanoseconds>(std::chrono::steady_clock::now().time_since_epoch()).count();
}
#endif

int main() {
    using Robot = vamp::robots::UR5;
    constexpr std::size_t rake = vamp::FloatVectorWidth;
    vamp::collision::Environment<float> env_f;
    for (std::size_t i = 0; i < NUM_BOXES; ++i) {
        const auto &b = UR5_BOXES[i];
        env_f.cuboids.push_back(vamp::collision::factory::cuboid::flat(b.pos[0], b.pos[1], b.pos[2], b.euler[0], b.euler[1], b.euler[2], b.half_extents[0], b.half_extents[1], b.half_extents[2]));
    }
    for (std::size_t i = 0; i < NUM_CYLS; ++i) {
        const auto &c = UR5_CYLS[i];
        env_f.cylinders.push_back(vamp::collision::factory::cylinder::center::flat(c.pos[0], c.pos[1], c.pos[2], c.euler[0], c.euler[1], c.euler[2], c.radius, c.length));
    }
    env_f.sort();
    vamp::collision::Environment<vamp::FloatVector<rake>> env(env_f);

    Robot::Configuration start_cfg(std::array<float, 6>{UR5_START[0], UR5_START[1], UR5_START[2], UR5_START[3], UR5_START[4], UR5_START[5]});
    Robot::Configuration goal_cfg(std::array<float, 6>{UR5_GOAL[0],  UR5_GOAL[1],  UR5_GOAL[2],  UR5_GOAL[3],  UR5_GOAL[4],  UR5_GOAL[5]});
    vamp::planning::RRTCSettings settings;
    auto rng = std::make_shared<vamp::rng::Halton<Robot>>();

    uint64_t t0 = get_system_cycles();
    auto res = vamp::planning::RRTC<Robot, rake, Robot::resolution>::solve(start_cfg, goal_cfg, env, settings, rng);
    uint64_t t1 = get_system_cycles();

    printf("Solved: %s | Valid: %s | Waypoints: %u | Iters: %u | Cost: %.6f | Elapsed: %llu\n",
           res.path.empty() ? "NO" : "YES", res.path.validate<rake>(env) ? "TRUE" : "FALSE",
           (unsigned)res.path.size(), (unsigned)res.iterations, (double)res.path.cost(), (unsigned long long)(t1 - t0));
    for (std::size_t i = 0; i < res.path.size(); ++i) {
        auto a = res.path[i].to_array();
        printf("  WP[%u]: [%.4f, %.4f, %.4f, %.4f, %.4f, %.4f]\n", (unsigned)i, a[0], a[1], a[2], a[3], a[4], a[5]);
    }
    printf("RISCV-TESTS DONE\n");
    return 0;
}
