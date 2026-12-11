// Metal compute check: osascript -l JavaScript metal-test.js
// Runs 5 dispatches of 4M threads x 512 FMA on the first Metal device and prints the rate and any command-buffer
// error. On a 780M expect about 3 TFLOP/s; "no Metal device" in the first 60 s after igpu-up.sh is normal.
ObjC.import('Metal'); ObjC.import('Foundation');
var out = [];
var devs = $.MTLCopyAllDevices();
if (!devs || devs.isNil() || devs.count == 0) { out.push('no Metal device'); }
else {
  var dev = devs.objectAtIndex(0);
  out.push('device: ' + ObjC.unwrap(dev.name));
  var src = '#include <metal_stdlib>\nusing namespace metal;\nkernel void k(device float *o [[buffer(0)]], uint i [[thread_position_in_grid]]) { float x = float(i); for (int j = 0; j < 512; j++) { x = x * 1.0001f + 0.5f; } o[i] = x; }';
  var err = Ref();
  var lib = dev.newLibraryWithSourceOptionsError($(src), $(), err);
  if (!lib || lib.isNil()) { out.push('compile failed: ' + (err[0] ? ObjC.unwrap(err[0].localizedDescription) : '?')); }
  else {
    var fn = lib.newFunctionWithName($('k'));
    var pso = dev.newComputePipelineStateWithFunctionError(fn, err);
    var N = 1 << 22; var buf = dev.newBufferWithLengthOptions(N * 4, 0);
    var q = dev.newCommandQueue;
    var t0 = $.NSDate.date;
    var cb;
    for (var rep = 0; rep < 5; rep++) {
      cb = q.commandBuffer; var enc = cb.computeCommandEncoder;
      enc.setComputePipelineState(pso); enc['setBuffer:offset:atIndex:'](buf, 0, 0);
      enc['dispatchThreadgroups:threadsPerThreadgroup:']({width: N / 256, height: 1, depth: 1}, {width: 256, height: 1, depth: 1});
      enc.endEncoding; cb.commit; cb.waitUntilCompleted;
    }
    var secs = -t0.timeIntervalSinceNow;
    out.push('status ' + cb.status + '  5x ' + N + ' threads x 512 FMA in ' + secs.toFixed(3) + ' s  => ' + (5 * N * 512 * 2 / secs / 1e9).toFixed(1) + ' GFLOP/s');
    out.push('cb error: ' + (cb.error && !cb.error.isNil() ? ObjC.unwrap(cb.error.localizedDescription) : 'none'));
  }
}
out.join('\n');
