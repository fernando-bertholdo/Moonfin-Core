import glob, sys
fs = glob.glob('/Users/runner/Library/Developer/Xcode/DerivedData/*/SourcePackages/checkouts/AetherEngine/Sources/AetherEngine/Diagnostics/PerFrameBenchmark.swift')
assert fs, 'AetherEngine checkout not found'
old = """        return nals.flatMap { nal in
            [UInt8(nal.count >> 24 & 0xFF), UInt8(nal.count >> 16 & 0xFF), UInt8(nal.count >> 8 & 0xFF),
             UInt8(nal.count & 0xFF)] + nal
        }"""
new = """        var out: [UInt8] = []
        for nal in nals {
            let n: Int = nal.count
            out.append(UInt8((n >> 24) & 0xFF))
            out.append(UInt8((n >> 16) & 0xFF))
            out.append(UInt8((n >> 8) & 0xFF))
            out.append(UInt8(n & 0xFF))
            out.append(contentsOf: nal)
        }
        return out"""
old2 = """        let nals: [[UInt8]] = [[35 << 1, 1, 0x50], sei]
            + (0 ..< 4).map { i in [19 << 1, 1] + (0 ..< sliceBytes / 4).map { UInt8(0x11 &+ UInt8(truncatingIfNeeded: $0 &* 7 &+ i)) | 1 } }"""
new2 = """        var nals: [[UInt8]] = [[35 << 1, 1, 0x50], sei]
        for i in 0 ..< 4 {
            var slice: [UInt8] = [19 << 1, 1]
            for j in 0 ..< sliceBytes / 4 {
                let v: UInt8 = UInt8(truncatingIfNeeded: j &* 7 &+ i)
                slice.append((0x11 &+ v) | 1)
            }
            nals.append(slice)
        }"""
old3 = """        func median(_ key: KeyPath<FrameUpscaler.StageTimes, Double>) -> Double {
            let sorted = steps.map { $0[keyPath: key] }.sorted()"""
new3 = """        func median(_ key: (FrameUpscaler.StageTimes) -> Double) -> Double {
            let sorted = steps.map(key).sorted()"""
for f in fs:
    s = open(f).read()
    # A cached checkout is already patched; leave it alone.
    if s.count(new) == 1 and s.count(new2) == 1 and s.count(new3) == 1:
        print('already patched', f)
        continue
    assert s.count(old) == 1 and s.count(old2) == 1 and s.count(old3) == 1, f
    open(f, 'w').write(s.replace(old, new).replace(old2, new2).replace(old3, new3))
    print('patched', f)
