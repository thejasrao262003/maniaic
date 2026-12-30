// The 3D viewer. Bundled with three.js (MIT) into docs/site/models.js.
import { WebGLRenderer, Scene, PerspectiveCamera, PMREMGenerator, DirectionalLight, MeshPhysicalMaterial, Group, Box3, Vector3, ACESFilmicToneMapping, Color } from 'three';
import { GLTFLoader } from 'three/examples/jsm/loaders/GLTFLoader.js';
import { MeshoptDecoder } from 'three/examples/jsm/libs/meshopt_decoder.module.js';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';
export function viewer(canvas, base, calm) {
  const r = new WebGLRenderer({ canvas, antialias: true, alpha: true }); r.toneMapping = ACESFilmicToneMapping; r.toneMappingExposure = .92; r.setPixelRatio(Math.min(devicePixelRatio, 2));
  const scene = new Scene(), cam = new PerspectiveCamera(28, 1, .1, 50), spin = new Group(); scene.add(spin); cam.position.set(0, .35, 5.4); cam.lookAt(0, 0, 0);
  scene.environment = new PMREMGenerator(r).fromScene(new RoomEnvironment(), .03).texture; scene.environmentIntensity = .55;
  const key = new DirectionalLight(0xffd9a0, 2.1); key.position.set(3, 4, 3); const rim = new DirectionalLight(0x9fd8ff, 2.4); rim.position.set(-4, 2, -3); scene.add(key, rim);
  const loader = new GLTFLoader().setMeshoptDecoder(MeshoptDecoder), got = {}, tilt = { hat: .32, goggles: .12, ship: .08 };
  const stuff = { clay: { color: 0xd8d2c8, roughness: .95 }, chrome: { color: 0xffffff, metalness: 1, roughness: .05 }, gold: { color: 0xffb53d, metalness: 1, roughness: .2 }, glass: { color: 0xffffff, roughness: .04, transmission: 1, thickness: .5, ior: 1.45 } };
  for (const k in stuff) stuff[k] = new MeshPhysicalMaterial(stuff[k]);
  let yaw = -.6, pitch = .1, vel = .006, down = null, want = 0, W = 0, H = 0, pop = 1;
  const get = n => got[n] ??= loader.loadAsync(base + n + '.glb').then(({ scene: o }) => { const b = new Box3().setFromObject(o), c = b.getCenter(new Vector3()), s = b.getSize(new Vector3()), g = new Group(), k = 2.25 / Math.max(s.x, s.y * 1.15, s.z); o.position.sub(c); g.add(o); g.scale.setScalar(k); o.traverse(m => { if (m.isMesh) m.userData.own = m.material; }); return g; });
  canvas.addEventListener('pointerdown', e => { down = [e.clientX, e.clientY]; canvas.setPointerCapture(e.pointerId); });
  canvas.addEventListener('pointermove', e => { if (!down) return; vel = (e.clientX - down[0]) * .01; yaw += vel; pitch = Math.max(-.7, Math.min(.9, pitch + (e.clientY - down[1]) * .006)); down = [e.clientX, e.clientY]; });
  for (const n of ['pointerup', 'pointercancel']) canvas.addEventListener(n, () => down = null);
  return {
    async show(name, made) { const id = ++want, g = await get(name); if (id !== want) return; if (spin.children[0] !== g) { spin.clear(); spin.add(g); pitch = tilt[name]; pop = calm ? 1 : 0; } g.traverse(m => { if (m.isMesh) m.material = stuff[made] || m.userData.own; }); },
    draw() {
      const w = canvas.clientWidth, h = canvas.clientHeight; if (!w) return; if (w !== W || h !== H) { W = w; H = h; r.setSize(w, h, false); cam.aspect = w / h; cam.updateProjectionMatrix(); }
      if (!down) { vel += ((calm ? 0 : .006) - vel) * .04; yaw += vel; } pop += (1 - pop) * .1; spin.rotation.set(pitch, yaw, 0); spin.scale.setScalar(.6 + .4 * pop); r.render(scene, cam);
    }
  };
}
