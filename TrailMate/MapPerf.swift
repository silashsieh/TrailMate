import os

// Lets Instruments show what each part of the map costs. A position tick should
// appear as dot-move, plus a camera-glide now and then while following, and
// never as scene-apply.
enum MapPerf {
    static let signposter = OSSignposter(subsystem: "com.harry.trailmate", category: "MapPerf")
}
