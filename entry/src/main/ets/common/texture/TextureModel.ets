// Port of feature/texture-generation domain/model (TextureFilterType, TextureParams + withDefaultsFor,
// FastNoiseTextureParams.defaultFor, GmicTextureParams) and the presentation tables (TextureCategory, titleRes,
// FastNoiseParams.fastNoiseConfig). Colours are ARGB numbers (unsigned).

export const CAT_ALL = 0;
export const CAT_FAVORITES = 1;
export const CAT_NATURE = 2;
export const CAT_MATERIALS = 3;
export const CAT_SPACE = 4;
export const CAT_PATTERNS = 5;
export const CAT_ABSTRACT = 6;
export const CATEGORY_TITLES: string[] = ['all', 'favorite', 'texture_category_nature', 'texture_category_materials',
  'texture_category_space', 'texture_category_patterns', 'texture_category_abstract'];

// TextureFilterType entries in enum order: [name, title string key]; the fast-noise ones come first
// (index 1..FAST_LAST), then BrushedMetal is 0 and the JH Labs / G'MIC ones follow.
export const TEXTURE_TYPES: string[][] = [
  ['BrushedMetal', 'texture_brushed_metal'],
  ['Brick', 'texture_brick'],
  ['Camouflage', 'texture_camouflage'],
  ['Cell', 'texture_cell'],
  ['Cloud', 'texture_cloud'],
  ['Crack', 'texture_crack'],
  ['Fabric', 'texture_fabric'],
  ['Foliage', 'texture_foliage'],
  ['Honeycomb', 'texture_honeycomb'],
  ['Ice', 'texture_ice'],
  ['Lava', 'texture_lava'],
  ['Nebula', 'texture_nebula'],
  ['Paper', 'texture_paper'],
  ['Rust', 'texture_rust'],
  ['Sand', 'texture_sand'],
  ['Smoke', 'texture_smoke'],
  ['Stone', 'texture_stone'],
  ['Terrain', 'texture_terrain'],
  ['Topography', 'texture_topography'],
  ['WaterRipple', 'texture_water_ripple'],
  ['AdvancedWood', 'texture_advanced_wood'],
  ['Grass', 'texture_grass'],
  ['Dirt', 'texture_dirt'],
  ['Leather', 'texture_leather'],
  ['Concrete', 'texture_concrete'],
  ['Asphalt', 'texture_asphalt'],
  ['Moss', 'texture_moss'],
  ['Fire', 'texture_fire'],
  ['Aurora', 'texture_aurora'],
  ['OilSlick', 'texture_oil_slick'],
  ['Watercolor', 'texture_watercolor'],
  ['AbstractFlow', 'texture_abstract_flow'],
  ['Opal', 'texture_opal'],
  ['DamascusSteel', 'texture_damascus_steel'],
  ['Lightning', 'texture_lightning'],
  ['Velvet', 'texture_velvet'],
  ['InkMarbling', 'texture_ink_marbling'],
  ['HolographicFoil', 'texture_holographic_foil'],
  ['Bioluminescence', 'texture_bioluminescence'],
  ['CosmicVortex', 'texture_cosmic_vortex'],
  ['LavaLamp', 'texture_lava_lamp'],
  ['EventHorizon', 'texture_event_horizon'],
  ['FractalBloom', 'texture_fractal_bloom'],
  ['ChromaticTunnel', 'texture_chromatic_tunnel'],
  ['EclipseCorona', 'texture_eclipse_corona'],
  ['StrangeAttractor', 'texture_strange_attractor'],
  ['FerrofluidCrown', 'texture_ferrofluid_crown'],
  ['Supernova', 'texture_supernova'],
  ['Iris', 'texture_iris'],
  ['PeacockFeather', 'texture_peacock_feather'],
  ['NautilusShell', 'texture_nautilus_shell'],
  ['RingedPlanet', 'texture_ringed_planet'],
  ['Geode', 'texture_geode'],
  ['PrismaticLight', 'texture_prismatic_light'],
  ['StainedGlass', 'texture_stained_glass'],
  ['KelpForest', 'texture_kelp_forest'],
  ['FrostFern', 'texture_frost_fern'],
  ['LiquidCrystal', 'texture_liquid_crystal'],
  ['DragonScales', 'texture_dragon_scales'],
  ['FireflySwarm', 'texture_firefly_swarm'],
  ['Mycelium', 'texture_mycelium'],
  ['Kintsugi', 'texture_kintsugi'],
  ['CarbonFiber', 'texture_carbon_fiber'],
  ['CircuitBoard', 'texture_circuit_board'],
  ['SoapFilm', 'texture_soap_film'],
  ['MoireGuilloche', 'texture_moire_guilloche'],
  ['SnakeSkin', 'texture_snake_skin'],
  ['Terrazzo', 'texture_terrazzo'],
  ['GalaxyFilaments', 'texture_galaxy_filaments'],
  ['VolcanicObsidian', 'texture_volcanic_obsidian'],
  ['MotherboardHeatmap', 'texture_motherboard_heatmap'],
  ['MicroscopicDiatoms', 'texture_microscopic_diatoms'],
  ['ReactionDiffusion', 'texture_reaction_diffusion'],
  ['CoralGrowth', 'texture_coral_growth'],
  ['SlimeMold', 'texture_slime_mold'],
  ['DendriticCrystal', 'texture_dendritic_crystal'],
  ['ElectricArcField', 'texture_electric_arc_field'],
  ['CloudChamber', 'texture_cloud_chamber'],
  ['TurbulentInk', 'texture_turbulent_ink'],
  ['CellularEmbryo', 'texture_cellular_embryo'],
  ['NeuralGarden', 'texture_neural_garden'],
  ['MagneticField', 'texture_magnetic_field'],
  ['RiverDelta', 'texture_river_delta'],
  ['LichenColony', 'texture_lichen_colony'],
  ['BacterialCulture', 'texture_bacterial_culture'],
  ['FluidVorticity', 'texture_fluid_vorticity'],
  ['CrystalGrowth', 'texture_crystal_growth'],
  ['GalacticWeb', 'texture_galactic_web'],
  ['VeinedLeaf', 'texture_veined_leaf'],
  ['PorousSponge', 'texture_porous_sponge'],
  ['RainOnGlass', 'texture_rain_on_glass'],
  ['EmberField', 'texture_ember_field'],
  ['QuantumFoam', 'texture_quantum_foam'],
  ['ChladniPlate', 'texture_chladni_plate'],
  ['CymaticRosette', 'texture_cymatic_rosette'],
  ['LichtenbergFigure', 'texture_lichtenberg_figure'],
  ['Quasicrystal', 'texture_quasicrystal'],
  ['Mandelbrot', 'texture_mandelbrot'],
  ['BurningShip', 'texture_burning_ship'],
  ['JuliaSet', 'texture_julia_set'],
  ['KaleidoscopeCrystal', 'texture_kaleidoscope_crystal'],
  ['SpectralPrism', 'texture_spectral_prism'],
  ['TopologicalKnot', 'texture_topological_knot'],
  ['XRayBotanical', 'texture_x_ray_botanical'],
  ['Chromatophore', 'texture_chromatophore'],
  ['BiomechanicalTissue', 'texture_biomechanical_tissue'],
  ['GildedFiligree', 'texture_gilded_filigree'],
  ['AncientRunes', 'texture_ancient_runes'],
  ['SolarGranulation', 'texture_solar_granulation'],
  ['LunarEjecta', 'texture_lunar_ejecta'],
  ['OceanCurrents', 'texture_ocean_currents'],
  ['InkWashMountains', 'texture_ink_wash_mountains'],
  ['NeonCity', 'texture_neon_city'],
  ['PhyllotaxisBloom', 'texture_phyllotaxis_bloom'],
  ['SierpinskiTriangle', 'texture_sierpinski_triangle'],
  ['ApollonianGasket', 'texture_apollonian_gasket'],
  ['HyperbolicTiling', 'texture_hyperbolic_tiling'],
  ['MoebiusWeave', 'texture_moebius_weave'],
  ['RorschachInkblot', 'texture_rorschach_inkblot'],
  ['SeismicInterference', 'texture_seismic_interference'],
  ['RayleighBenard', 'texture_rayleigh_benard'],
  ['OrigamiFacets', 'texture_origami_facets'],
  ['FiberOpticBundle', 'texture_fiber_optic_bundle'],
  ['OrganicFibers', 'texture_organic_fibers'],
  ['GmicReactionDiffusion', 'texture_reaction_diffusion'],
  ['Truchet', 'texture_truchet'],
  ['Caustics', 'texture_caustics'],
  ['Cellular', 'texture_cellular'],
  ['Check', 'texture_checkerboard'],
  ['FBM', 'texture_fbm'],
  ['Marble', 'texture_marble'],
  ['Plasma', 'texture_plasma'],
  ['Quilt', 'texture_quilt'],
  ['Wood', 'texture_wood']
];

export function typeIndex(name: string): number {
  return TEXTURE_TYPES.findIndex((t: string[]) => t[0] === name);
}

export const T_BRUSHED_METAL = 0;
export const T_FAST_LAST = typeIndex('FiberOpticBundle');
export const T_ORGANIC_FIBERS = typeIndex('OrganicFibers');
export const T_GMIC_RD = typeIndex('GmicReactionDiffusion');
export const T_TRUCHET = typeIndex('Truchet');
export const T_CAUSTICS = typeIndex('Caustics');
export const T_CELLULAR = typeIndex('Cellular');
export const T_CHECK = typeIndex('Check');
export const T_FBM = typeIndex('FBM');
export const T_MARBLE = typeIndex('Marble');
export const T_PLASMA = typeIndex('Plasma');
export const T_QUILT = typeIndex('Quilt');
export const T_WOOD = typeIndex('Wood');

export function isFastNoise(t: number): boolean {
  return t >= 1 && t <= T_FAST_LAST;
}

export function isGmic(t: number): boolean {
  return t === T_ORGANIC_FIBERS || t === T_GMIC_RD || t === T_TRUCHET;
}

const NATURE: string[] = ['Grass', 'Dirt', 'Foliage', 'Sand', 'WaterRipple', 'KelpForest', 'FrostFern', 'FireflySwarm',
  'Mycelium', 'CoralGrowth', 'SlimeMold', 'VeinedLeaf', 'RiverDelta', 'LichenColony', 'BacterialCulture',
  'RainOnGlass', 'OceanCurrents', 'InkWashMountains', 'PhyllotaxisBloom'];
const MATERIALS: string[] = ['BrushedMetal', 'Brick', 'Fabric', 'Ice', 'Paper', 'Rust', 'Stone', 'AdvancedWood',
  'Leather', 'Concrete', 'Asphalt', 'Opal', 'DamascusSteel', 'Velvet', 'HolographicFoil', 'Geode', 'StainedGlass',
  'LiquidCrystal', 'DragonScales', 'Kintsugi', 'CarbonFiber', 'CircuitBoard', 'SoapFilm', 'SnakeSkin', 'Terrazzo',
  'VolcanicObsidian'];
const SPACE: string[] = ['Nebula', 'Aurora', 'CosmicVortex', 'EventHorizon', 'EclipseCorona', 'Supernova',
  'RingedPlanet', 'GalaxyFilaments', 'GalacticWeb', 'QuantumFoam', 'SolarGranulation', 'LunarEjecta'];
const PATTERNS: string[] = ['Check', 'Quilt', 'Honeycomb', 'Topography', 'MoireGuilloche', 'MotherboardHeatmap',
  'ChladniPlate', 'CymaticRosette', 'Quasicrystal', 'Mandelbrot', 'BurningShip', 'JuliaSet', 'KaleidoscopeCrystal',
  'TopologicalKnot', 'AncientRunes', 'SierpinskiTriangle', 'ApollonianGasket', 'HyperbolicTiling', 'MoebiusWeave',
  'RorschachInkblot', 'OrigamiFacets', 'Truchet'];

export function categoryOf(t: number): number {
  const n = TEXTURE_TYPES[t][0];
  if (NATURE.indexOf(n) >= 0) {
    return CAT_NATURE;
  }
  if (MATERIALS.indexOf(n) >= 0) {
    return CAT_MATERIALS;
  }
  if (SPACE.indexOf(n) >= 0) {
    return CAT_SPACE;
  }
  if (PATTERNS.indexOf(n) >= 0) {
    return CAT_PATTERNS;
  }
  return CAT_ABSTRACT;
}

export const GRID_TYPES: string[] = ['grid_random', 'grid_square', 'grid_hexagonal', 'grid_octagonal',
  'grid_triangular'];

export const ORGANIC_PALETTES: string[] = ['Default', 'Hsv', 'Lines', 'Hot', 'Cool', 'Jet', 'Flag', 'Cube', 'Rainbow',
  'Parula', 'Spring', 'Summer', 'Autumn', 'Winter', 'Bone', 'Copper', 'Pink', 'Vga', 'Algae', 'Amp', 'Balance',
  'Curl', 'Deep', 'Delta', 'Dense', 'Diff', 'Gray', 'Haline', 'Ice', 'Matter', 'Oxy', 'Phase', 'Rain', 'Solar',
  'Speed', 'Tarn', 'Tempo', 'Thermal', 'Topo', 'Turbid', 'Aurora', 'Hocuspocus', 'Srb2', 'Uzebox', 'Amiga7800',
  'Amiga7800Mess', 'FornaxVoid1'];
export const RD_MODES: string[] = ['Monochrome', 'MonochromeWithAlpha', 'Rgb', 'RgbWithAlpha'];
export const TRUCHET_TYPES: string[] = ['Straight', 'Curved'];
export const TRUCHET_COLOR_MODES: string[] = ['WhiteOnBlack', 'BlackOnWhite', 'WhiteOnTransparent',
  'BlackOnTransparent', 'TransparentOnWhite', 'TransparentOnBlack', 'Random'];

// EnumParam: name.toReadableName() (a space before each inner capital after a lower-case letter)
export function readableName(n: string): string {
  return n.replace(/([a-z])([A-Z])/g, '$1 $2');
}

function u(c: number): number {
  return c >>> 0;
}

export class FastNoiseParamsT {
  seed: number = 1337;
  scale: number = 0.01;
  values: number[] = [];
  colors: number[] = [];

  copy(): FastNoiseParamsT {
    const p = new FastNoiseParamsT();
    p.seed = this.seed;
    p.scale = this.scale;
    p.values = this.values.slice();
    p.colors = this.colors.slice();
    return p;
  }
}

export class OrganicFibersParamsT {
  agentDensity: number = 20;
  iterations: number = 20;
  orientations: number = 3;
  sensorDistance: number = 15;
  sensorAngle: number = 15;
  motionDistance: number = 3;
  motionAngle: number = 15;
  motionMoment: number = 30;
  trailBlur: number = 1;
  particleSize: number = 19;
  particleThickness: number = 10;
  quantizedOrientations: number = 24;
  opacity: number = 50;
  sharpening: number = 0;
  palette: number = 33; // Solar
}

export class GmicTextureParamsT {
  of: OrganicFibersParamsT = new OrganicFibersParamsT();
  rdIterations: number = 5;
  rdSize: number = 5;
  rdMode: number = 0;
  trScale: number = 32;
  trRadius: number = 5;
  trSmoothness: number = 1;
  trType: number = 1; // Curved
  trColorMode: number = 0; // WhiteOnBlack
}

// TextureParams (all the fields of the source; one object serves every type)
export class TextureParamsT {
  type: number = T_BRUSHED_METAL;
  color: number = u(-7829368);
  radius: number = 10;
  monochrome: boolean = true;
  shine: number = 0.1;
  scale: number = 32;
  brightness: number = 10;
  amount: number = 1;
  turbulence: number = 1;
  dispersion: number = 0;
  time: number = 0;
  samples: number = 2;
  backgroundColor: number = u(-16777216);
  foregroundColor: number = u(-1);
  xScale: number = 8;
  yScale: number = 8;
  fuzziness: number = 0;
  stretch: number = 1;
  angle: number = 0;
  angleCoefficient: number = 0;
  gradientCoefficient: number = 0;
  f1: number = 1;
  f2: number = 0;
  f3: number = 0;
  f4: number = 0;
  randomness: number = 0;
  gridType: number = 2; // Hexagonal
  distancePower: number = 2;
  octaves: number = 4;
  h: number = 1;
  lacunarity: number = 2;
  gain: number = 0.5;
  bias: number = 0.5;
  turbulenceFactor: number = 0.4;
  scaling: number = 0;
  iterations: number = 25000;
  a: number = -0.59;
  b: number = 0.2;
  c: number = 0.1;
  d: number = 0;
  k: number = 0;
  rings: number = 0.5;
  fast: FastNoiseParamsT | undefined = undefined;
  gmic: GmicTextureParamsT = new GmicTextureParamsT();

  copy(): TextureParamsT {
    const p = new TextureParamsT();
    Object.keys(this).forEach((k: string) => {
      Reflect.set(p, k, Reflect.get(this, k));
    });
    p.fast = this.fast?.copy();
    const g = new GmicTextureParamsT();
    Object.keys(this.gmic).forEach((k: string) => {
      Reflect.set(g, k, Reflect.get(this.gmic, k));
    });
    const of = new OrganicFibersParamsT();
    Object.keys(this.gmic.of).forEach((k: string) => {
      Reflect.set(of, k, Reflect.get(this.gmic.of, k));
    });
    g.of = of;
    p.gmic = g;
    return p;
  }

  key(): string {
    return JSON.stringify(this);
  }
}

// FastNoiseTextureParams.defaultFor: [scale, value1..value5, colours...]
const FAST_DEFAULTS: Record<string, number[]> = {
  'Brick': [0.02, 2.15, 0.09, 0.18, 0.42, 0.55, -4674151, -9493480, -4830158, -2655659],
  'Camouflage': [0.007, 0.36, 0.58, 0.76, 28, 0.035, -14670055, -11574988, -8887484, -4938633],
  'Cell': [0.018, 0.92, 0.12, 0.28, 6, 0.42, -15721948, -14586248, -10825272, -3538956],
  'Cloud': [0.0045, 0.48, 0.22, 0.62, 24, 0.92, -9459236, -6378052, -459777],
  'Crack': [0.019, 0.065, 0.72, 9, 0.72, 0.45, -7502988, -4147547, -15330286, -11186619],
  'Fabric': [0.018, 28, 28, 0.14, 0.48, 0.1, -11965566, -8874585, -14271413, -4797740],
  'Foliage': [0.022, 0.72, 0.16, 0.38, 0.62, 0.58, -15717869, -14394331, -11625923, -5976475],
  'Honeycomb': [0.018, 0.095, 0.5, 0.12, 0.72, 0.35, -14413051, -9487864, -1729774, -11172],
  'Ice': [0.014, 0.075, 0.48, 0.64, 8, 0.32, -15377799, -8795940, -2558731, -655361],
  'Lava': [0.008, 32, 1.35, 0.55, 0.52, 0.72, -15594742, -2807030, -11174],
  'Nebula': [0.004, 44, 0.64, 0.38, 0.72, 1.45, -16447725, -11262601, -14456926, -875297],
  'Paper': [0.012, 72, 0.24, 0.16, 0.14, 0.35, -1780562, -661047, -4875152, -7706559],
  'Rust': [0.009, 0.55, 0.0, 0.42, 16, 1.25, -10919835, -12970229, -6603245, -2066398],
  'Sand': [0.005, 12, 0.32, 0.62, 0.22, 1.18, -6659282, -2709414, -862835],
  'Smoke': [0.006, 34, 0.56, 2.2, 1.35, 0.5, -15658216, -12301742, -2762275],
  'Stone': [0.011, 0.3, 0.58, 0.024, 18, 1.12, -13355722, -5593185, -1909037],
  'Terrain': [0.0045, 0.34, 0.7, 0.46, 0.58, 0.86, -15118989, -10516673, -9147299, -1446168],
  'Topography': [0.0055, 16, 0.11, 0.42, 12, 1.1, -15254469, -4863606, -858442],
  'WaterRipple': [0.0075, 22, 22, 0.58, 0.55, 0.62, -16305066, -15298898, -4589582],
  'AdvancedWood': [0.0039, 11.4, 0.3, 15, 7.42, 0.17, -12969717, -4624846, -14873337],
  'Grass': [0.012, 1, 50, 1, 0.35, 0.45, -12965096, -14857953, -11695566, -6568870],
  'Dirt': [0.009, 0.62, 0.35, 0.22, 0.68, 0.52, -14018290, -9879002, -6195635, -5135732],
  'Leather': [0.011, 0.58, 0.42, 0.5, 0.38, 0.035, -13625841, -8700635, -5018813, -14939128],
  'Concrete': [0.014, 0.45, 0.28, 0.65, 0.14, 1.08, -10856107, -6711666, -3685447, -13290190],
  'Asphalt': [0.02, 0.72, 0.44, 0.28, 0.48, 1.3, -15263462, -12697022, -7763067, -5199467],
  'Moss': [0.018, 0.74, 0.58, 0.38, 0.62, 0.46, -14080746, -14072548, -10190780, -5128855],
  'Fire': [0.006, 8, 36, 0.78, 0.18, 0.62, -15726585, -4908280, -34294, -5750],
  'Aurora': [0.004, 7, 34, 0.72, 0.2, 1.32, -16379353, -12396128, -10099480, -5935646],
  'OilSlick': [0.008, 13, 32, 0.82, 0.3, 1.2, -15724518, -2805093, -14297904, -998596],
  'Watercolor': [0.006, 0.72, 0.65, 0.38, 0.22, 0.62, -726056, -13402189, -2597511, -11976842],
  'AbstractFlow': [0.006, 12, 46, 0.3, 1.25, 0.62, -15658712, -11446823, -2208845, -8457497],
  'Opal': [0.007, 0.82, 0.48, 8, 28, 0.62, -2234145, -11545135, -1019210, -14249],
  'DamascusSteel': [0.006, 22, 0.72, 34, 0.58, 1.4, -15262688, -10063238, -3616558, -13611945],
  'Lightning': [0.006, 7, 42, 0.055, 0.82, 0.9, -16579054, -14334296, -9909761, -852737],
  'Velvet': [0.014, 0.78, 0.18, 0.7, 0.62, 0.34, -15268578, -10610838, -4110152, -1005864],
  'InkMarbling': [0.006, 14, 48, 0.52, 0.5, 1.25, -792109, -15316104, -6477495, -14936015],
  'HolographicFoil': [0.008, 12, 0.7, 0.82, 0.3, 0.72, -3287842, -11672094, -1484088, -529806],
  'Bioluminescence': [0.009, 0.72, 0.58, 30, 0.86, 0.62, -16573926, -16035507, -14620990, -3866639],
  'CosmicVortex': [0.008, 5, 12, 0.52, 0.28, 0.82, -16645365, -14202200, -7520574, -8800],
  'LavaLamp': [0.007, 6, 0.24, 32, 0.58, 1.3, -14939863, -49791, -30172, -11172],
  'EventHorizon': [0.008, 0.72, 0.15, 0.065, 0.82, 0.22, -16711417, -42472, -8029, -8632065],
  'FractalBloom': [0.01, 7, 5, 4.2, 0.7, 0.72, -16185829, -10927914, -49517, -6006],
  'ChromaticTunnel': [0.009, 18, 5.5, 7, 0.48, 0.78, -16579306, -16722433, -54116, -3656],
  'EclipseCorona': [0.008, 0.23, 0.2, 34, 0.62, 0.8, -16645366, -9020417, -25787, -1],
  'StrangeAttractor': [0.01, 3, 18, 6, 0.035, 0.8, -16579311, -15410747, -50567, -3659],
  'FerrofluidCrown': [0.012, 19, 0.14, 0.22, 0.86, 0.42, -1515052, -16316148, -13288125, -2492417],
  'Supernova': [0.01, 0.27, 0.075, 0.72, 0.68, 0.24, -16645365, -9886793, -45790, -3387],
  'Iris': [0.014, 0.12, 0.38, 46, 0.72, 0.82, -16250355, -15583674, -13125979, -1657264],
  'PeacockFeather': [0.012, 0.24, 54, 0.58, 0.8, 0.42, -16378609, -15303339, -15578948, -1786811],
  'NautilusShell': [0.011, 3.4, 19, 0.13, 0.68, 0.46, -15392216, -11915998, -2511495, -3887],
  'RingedPlanet': [0.009, 0.24, 0.72, 0.16, 0.62, 0.25, -16645107, -15391923, -1733534, -7770],
  'Geode': [0.008, 0.78, 0.42, 0.82, 0.58, 1.45, 0xFF120E20, 0xFF7046A8, 0xFF3ED7D1, 0xFFF4DDA6],
  'PrismaticLight': [0.008, 0.72, 0.82, 0.84, 0.72, 1.45, 0xFF07091A, 0xFF246DD8, 0xFFE94DA9, 0xFFFFE47A],
  'StainedGlass': [0.008, 0.54, 0.48, 0.84, 0.38, 1.35, 0xFF120F18, 0xFF2E8BD2, 0xFFE54472, 0xFFFFD34E],
  'KelpForest': [0.006, 0.72, 0.78, 0.68, 0.64, 1.45, 0xFF031C22, 0xFF07594F, 0xFF42A66E, 0xFFD1F29B],
  'FrostFern': [0.008, 0.78, 0.62, 0.82, 0.68, 1.45, 0xFF10273A, 0xFF559AB4, 0xFFB8E8ED, 0xFFE8FBFF],
  'LiquidCrystal': [0.008, 0.66, 0.62, 0.58, 0.72, 1.30, 0xFF090A18, 0xFF18BFD2, 0xFFE142A9, 0xFFFFE96A],
  'DragonScales': [0.007, 0.66, 0.28, 0.82, 0.52, 1.45, 0xFF071913, 0xFF17664B, 0xFF39B778, 0xFFE0C96B],
  'FireflySwarm': [0.007, 0.52, 0.82, 0.88, 0.95, 1.60, 0xFF020B12, 0xFF0B4D49, 0xFF80D85A, 0xFFFFFFB0],
  'Mycelium': [0.008, 0.78, 0.72, 0.80, 0.66, 1.55, 0xFF07100B, 0xFF24452E, 0xFFB7C985, 0xFFF4E8C1],
  'Kintsugi': [0.008, 0.60, 0.48, 0.82, 0.70, 1.35, 0xFF10131A, 0xFF344158, 0xFFD99B32, 0xFFFFE7A3],
  'CarbonFiber': [0.010, 0.72, 0.30, 0.82, 0.34, 1.65, 0xFF030405, 0xFF15191C, 0xFF343B40, 0xFF88949B],
  'CircuitBoard': [0.008, 0.72, 0.32, 0.86, 0.60, 1.55, 0xFF03170F, 0xFF075A3B, 0xFFC28B28, 0xFF7BFFD1],
  'SoapFilm': [0.007, 0.68, 0.72, 0.55, 0.72, 1.25, 0xFF10182B, 0xFF20CDE2, 0xFFF45CB4, 0xFFFFE66D],
  'MoireGuilloche': [0.008, 0.64, 0.40, 0.82, 0.38, 1.65, 0xFF070914, 0xFF2747A5, 0xFFBD4BC8, 0xFFF2EAFB],
  'SnakeSkin': [0.009, 0.62, 0.40, 0.72, 0.40, 1.35, 0xFF17170E, 0xFF4E5A2D, 0xFF9DA75A, 0xFFB8D7A4],
  'Terrazzo': [0.008, 0.48, 0.42, 0.78, 0.20, 1.35, 0xFFE5DCCF, 0xFF315C72, 0xFFC85554, 0xFFE5A73D],
  'GalaxyFilaments': [0.007, 0.78, 0.70, 0.84, 0.72, 1.65, 0xFF02030A, 0xFF173B78, 0xFF8137A6, 0xFFD9EEFF],
  'VolcanicObsidian': [0.008, 0.72, 0.58, 0.84, 0.52, 1.70, 0xFF020304, 0xFF17141D, 0xFF3B2744, 0xFFEF6C3D],
  'MotherboardHeatmap': [0.008, 0.62, 0.38, 0.76, 0.68, 1.45, 0xFF07120E, 0xFF08705B, 0xFFFF7B22, 0xFFFFF1A8],
  'MicroscopicDiatoms': [0.007, 0.62, 0.30, 0.74, 0.58, 1.35, 0xFF082431, 0xFF1E7181, 0xFF74D8C9, 0xFFD9C8FF],
  'ReactionDiffusion': [0.009, 0.82, 0.74, 0.80, 0.50, 1.60, 0xFF090B17, 0xFF303785, 0xFFE64C93, 0xFF59EBB0],
  'CoralGrowth': [0.008, 0.68, 0.62, 0.70, 0.72, 1.40, 0xFF071D2A, 0xFFEA536E, 0xFFFFA468, 0xFFFFC2D8],
  'SlimeMold': [0.008, 0.80, 0.82, 0.84, 0.66, 1.65, 0xFF08110A, 0xFF596F17, 0xFFD5D928, 0xFFFFF5A0],
  'DendriticCrystal': [0.008, 0.68, 0.52, 0.80, 0.82, 1.50, 0xFF071829, 0xFF25678C, 0xFFA8E5F0, 0xFFDFFFFF],
  'ElectricArcField': [0.008, 0.72, 0.72, 0.82, 0.90, 1.55, 0xFF030511, 0xFF173A91, 0xFF32C8FF, 0xFFFFFFFF],
  'CloudChamber': [0.008, 0.55, 0.70, 0.86, 0.70, 1.60, 0xFF080913, 0xFF2D416A, 0xFF9BC5E7, 0xFFEAF2FF],
  'TurbulentInk': [0.006, 0.70, 0.78, 0.68, 0.62, 1.40, 0xFFF0E8D8, 0xFF174A72, 0xFF9E284F, 0xFF171629],
  'CellularEmbryo': [0.008, 0.62, 0.48, 0.72, 0.58, 1.35, 0xFF220E26, 0xFF723259, 0xFFE07B93, 0xFFFFD0B3],
  'NeuralGarden': [0.008, 0.76, 0.82, 0.84, 0.64, 1.65, 0xFF06120D, 0xFF11684A, 0xFF6BD87A, 0xFFB8FFBA],
  'MagneticField': [0.008, 0.68, 0.42, 0.74, 0.72, 1.40, 0xFF070A17, 0xFF2452A0, 0xFFE23D70, 0xFFFFE5A6],
  'RiverDelta': [0.006, 0.76, 0.86, 0.84, 0.48, 1.65, 0xFF25190E, 0xFF8B693B, 0xFF1688A5, 0xFF8EDDE0],
  'LichenColony': [0.009, 0.64, 0.58, 0.70, 0.48, 1.35, 0xFF29291A, 0xFF66743A, 0xFFB1B85B, 0xFFC7D9A7],
  'BacterialCulture': [0.009, 0.68, 0.62, 0.68, 0.58, 1.35, 0xFF160C20, 0xFF663078, 0xFFE05C9E, 0xFFFFD37C],
  'FluidVorticity': [0.007, 0.72, 0.78, 0.70, 0.72, 1.40, 0xFF071326, 0xFF1655A2, 0xFFE44574, 0xFFFFD36E],
  'CrystalGrowth': [0.008, 0.64, 0.48, 0.80, 0.78, 1.50, 0xFF101525, 0xFF3F62A1, 0xFFA9D8EE, 0xFFFFF0C2],
  'GalacticWeb': [0.007, 0.72, 0.68, 0.80, 0.86, 1.55, 0xFF010208, 0xFF182B69, 0xFF6B3EA0, 0xFFFFE9CA],
  'VeinedLeaf': [0.004, 0.68, 0.52, 0.78, 0.62, 1.40, 0xFF07180C, 0xFF1E6732, 0xFF75BC50, 0xFFD6E782],
  'PorousSponge': [0.009, 0.64, 0.42, 0.72, 0.42, 1.35, 0xFF5B3718, 0xFFB16C27, 0xFFE5B24E, 0xFFFFE2A0],
  'RainOnGlass': [0.008, 0.68, 0.58, 0.74, 0.78, 1.40, 0xFF071728, 0xFF194C70, 0xFF69BDD2, 0xFFDFFBFF],
  'EmberField': [0.008, 0.72, 0.62, 0.76, 0.88, 1.55, 0xFF100504, 0xFF76200B, 0xFFF05A14, 0xFFFFE06B],
  'QuantumFoam': [0.008, 0.72, 0.78, 0.72, 0.78, 1.50, 0xFF060616, 0xFF353499, 0xFF23C9CB, 0xFFF66AC2],
  'ChladniPlate': [0.008, 0.76, 0.28, 0.88, 0.36, 1.70, 0xFF06080B, 0xFF2E343A, 0xFF8E9AA3, 0xFFF1D78A],
  'CymaticRosette': [0.001, 0.68, 0.44, 0.78, 0.76, 1.45, 0xFF071426, 0xFF176FB0, 0xFF55D3DE, 0xFFFF6500],
  'LichtenbergFigure': [0.008, 0.72, 0.66, 0.84, 0.90, 1.60, 0xFF08030C, 0xFF5E176E, 0xFFE544A7, 0xFFFFE9FF],
  'Quasicrystal': [0.008, 0.70, 0.36, 0.76, 0.62, 1.45, 0xFF090B18, 0xFF2854A0, 0xFF27BEBB, 0xFFFFD962],
  'Mandelbrot': [0.004, 0.82, 0.36, 0.86, 0.58, 1.70, 0xFF02030B, 0xFF173B72, 0xFF7B2EA3, 0xFFFFC85C],
  'BurningShip': [0.0035, 0.82, 0.44, 0.86, 0.62, 1.70, 0xFF050207, 0xFF5A1728, 0xFFE54522, 0xFFFFD56A],
  'JuliaSet': [0.004, 0.82, 0.58, 0.86, 0.60, 1.70, 0xFF030713, 0xFF214E96, 0xFF8B46C7, 0xFFFFE2A8],
  'KaleidoscopeCrystal': [0.008, 0.80, 0.58, 0.84, 0.56, 1.60, 0xFF090B1C, 0xFF2367B7, 0xFFE04DA4, 0xFF62F5CA],
  'SpectralPrism': [0.008, 0.64, 0.58, 0.80, 0.80, 1.45, 0xFF080A12, 0xFF225CD1, 0xFFDD3DAD, 0xFF72F5B3],
  'TopologicalKnot': [0.008, 0.62, 0.54, 0.82, 0.76, 1.55, 0xFF040713, 0xFF24579A, 0xFFC245D6, 0xFFFFE29A],
  'XRayBotanical': [0.008, 0.66, 0.48, 0.76, 0.74, 1.45, 0xFF020A0B, 0xFF0C4F50, 0xFF5CC7A7, 0xFFE8FFE0],
  'Chromatophore': [0.008, 0.68, 0.52, 0.72, 0.70, 1.40, 0xFF160918, 0xFF6A275F, 0xFFE2576F, 0xFF5CF277],
  'BiomechanicalTissue': [0.008, 0.66, 0.58, 0.78, 0.62, 1.50, 0xFF100C12, 0xFF553444, 0xFFB97472, 0xFFF0CAB0],
  'GildedFiligree': [0.008, 0.68, 0.46, 0.82, 0.74, 1.55, 0xFF0A1019, 0xFF163B58, 0xFFC38A2A, 0xFFFFE49A],
  'AncientRunes': [0.008, 0.62, 0.54, 0.78, 0.72, 1.50, 0xFF0B0C12, 0xFF34364A, 0xFFA85F35, 0xFFFFD27A],
  'SolarGranulation': [0.008, 0.72, 0.58, 0.74, 0.86, 1.50, 0xFF1C0502, 0xFF8B2108, 0xFFF06A12, 0xFFFFF0A0],
  'LunarEjecta': [0.008, 0.64, 0.48, 0.80, 0.50, 1.50, 0xFF0B0D11, 0xFF353A42, 0xFF8B9098, 0xFFE6E1D5],
  'OceanCurrents': [0.007, 0.70, 0.72, 0.76, 0.68, 1.45, 0xFF031629, 0xFF075B8B, 0xFF21B9C2, 0xFFD9FFF5],
  'InkWashMountains': [0.006, 0.62, 0.58, 0.72, 0.42, 1.40, 0xFFF1EBDD, 0xFF9A9A91, 0xFF444844, 0xFF111716],
  'NeonCity': [0.008, 0.68, 0.52, 0.80, 0.86, 1.55, 0xFF02040C, 0xFF142D59, 0xFFE638A1, 0xFF57F5E9],
  'PhyllotaxisBloom': [0.008, 0.68, 0.62, 0.82, 0.72, 1.50, 0xFF07100D, 0xFF1F6F4A, 0xFFE0A733, 0xFFFFD36A],
  'SierpinskiTriangle': [0.008, 0.68, 0.50, 0.82, 0.66, 1.55, 0xFF050713, 0xFF244B9A, 0xFF46BFD0, 0xFFFFE49A],
  'ApollonianGasket': [0.008, 0.66, 0.52, 0.80, 0.72, 1.50, 0xFF080511, 0xFF542778, 0xFFD34EAD, 0xFF75E8FF],
  'HyperbolicTiling': [0.008, 0.62, 0.72, 0.80, 0.74, 1.50, 0xFF050A14, 0xFF2454A0, 0xFF30B9B0, 0xFFFF7A8A],
  'MoebiusWeave': [0.008, 0.66, 0.62, 0.76, 0.68, 1.45, 0xFF080A16, 0xFF374A94, 0xFFB34EC2, 0xFF8FE3FF],
  'RorschachInkblot': [0.006, 0.64, 0.92, 0.74, 0.68, 1.65, 0xFFF1EBDD, 0xFF8B8590, 0xFF3D283E, 0xFF100C14],
  'SeismicInterference': [0.008, 0.64, 0.52, 0.78, 0.72, 1.50, 0xFF070A12, 0xFF315B8D, 0xFFE36A42, 0xFFE7F2FF],
  'RayleighBenard': [0.008, 0.70, 0.62, 0.72, 0.82, 1.50, 0xFF180603, 0xFF862208, 0xFFE76A16, 0xFFFFEDA0],
  'OrigamiFacets': [0.008, 0.72, 0.68, 0.88, 0.42, 1.55, 0xFF10121C, 0xFF58678B, 0xFFB9C3D5, 0xFFF08470],
  'FiberOpticBundle': [0.008, 0.72, 0.62, 0.82, 0.88, 1.55, 0xFF02040D, 0xFF183C88, 0xFF36D7E1, 0xFFE8FFFF]
};

export function fastDefaultsFor(t: number): FastNoiseParamsT {
  const d = FAST_DEFAULTS[TEXTURE_TYPES[t][0]];
  const p = new FastNoiseParamsT();
  p.seed = 1337;
  p.scale = d[0];
  p.values = d.slice(1, 6);
  p.colors = d.slice(6).map((c: number) => c >>> 0);
  return p;
}

// TextureParams.withDefaultsFor
export function withDefaultsFor(src: TextureParamsT, t: number): TextureParamsT {
  const p = src.copy();
  p.type = t;
  if (isFastNoise(t)) {
    p.fast = fastDefaultsFor(t);
    return p;
  }
  p.fast = undefined;
  if (t === T_BRUSHED_METAL) {
    p.color = u(-7829368);
    p.radius = 10;
    p.amount = 0.1;
    p.monochrome = true;
    p.shine = 0.1;
  } else if (t === T_CAUSTICS) {
    p.scale = 32;
    p.brightness = 10;
    p.amount = 1;
    p.turbulence = 1;
    p.dispersion = 0;
    p.time = 0;
    p.samples = 2;
    p.backgroundColor = u(-8806401);
  } else if (t === T_CELLULAR) {
    p.color = u(-1);
    p.scale = 32;
    p.stretch = 1;
    p.angle = 0;
    p.angleCoefficient = 0;
    p.gradientCoefficient = 0;
    p.f1 = 1;
    p.f2 = 0;
    p.f3 = 0;
    p.f4 = 0;
    p.randomness = 0;
    p.gridType = 2;
    p.distancePower = 2;
    p.turbulence = 1;
    p.amount = 1;
    p.gain = 0.5;
    p.bias = 0.5;
  } else if (t === T_CHECK) {
    p.foregroundColor = u(-1);
    p.backgroundColor = u(-16777216);
    p.xScale = 8;
    p.yScale = 8;
    p.fuzziness = 0;
    p.angle = 0;
  } else if (t === T_FBM) {
    p.amount = 1;
    p.scale = 32;
    p.stretch = 1;
    p.angle = 0;
    p.octaves = 4;
    p.h = 1;
    p.lacunarity = 2;
    p.gain = 0.5;
    p.bias = 0.5;
  } else if (t === T_MARBLE) {
    p.scale = 32;
    p.stretch = 1;
    p.angle = 0;
    p.turbulence = 1;
    p.turbulenceFactor = 0.4;
  } else if (t === T_PLASMA) {
    p.color = u(-16777216);
    p.turbulence = 1;
    p.scaling = 0;
  } else if (t === T_QUILT) {
    p.iterations = 25000;
    p.a = -0.59;
    p.b = 0.2;
    p.c = 0.1;
    p.d = 0;
    p.k = 0;
  } else if (t === T_WOOD) {
    p.rings = 2;
    p.turbulence = 1;
    p.gain = 0.5;
    p.bias = 0.5;
    p.scale = 32;
    p.stretch = 1;
    p.angle = 0;
  } else if (isGmic(t)) {
    p.gmic = new GmicTextureParamsT();
  }
  return p;
}

// FastNoiseParams.fastNoiseConfig: value sliders [title key, min, max, roundTo] and colour titles
export class ParamInfo {
  title: string;
  min: number;
  max: number;
  roundTo: number;

  constructor(title: string, min: number, max: number, roundTo: number) {
    this.title = title;
    this.min = min;
    this.max = max;
    this.roundTo = roundTo;
  }
}

export class FastNoiseConfig {
  values: ParamInfo[];
  colors: string[];

  constructor(values: ParamInfo[], colors: string[]) {
    this.values = values;
    this.colors = colors;
  }
}

function unit(t: string, r: number = 2): ParamInfo {
  return new ParamInfo(t, 0, 1, r);
}

function prm(t: string, min: number, max: number, r: number = 2): ParamInfo {
  return new ParamInfo(t, min, max, r);
}

function distortion(): ParamInfo {
  return prm('distortion', 0, 64);
}

function contrast(): ParamInfo {
  return prm('contrast', 0, 3);
}

function cfg(values: ParamInfo[], colors: string[]): FastNoiseConfig {
  return new FastNoiseConfig(values, colors.map((c: string) => `texture_${c}_color`));
}

function normalized(a: string, b: string, c: string, d: string): FastNoiseConfig {
  return cfg([unit(a), unit(b), unit(c), unit(d), contrast()], ['background', 'primary', 'secondary', 'highlight']);
}

export function fastNoiseConfig(t: number): FastNoiseConfig {
  switch (TEXTURE_TYPES[t][0]) {
    case 'Brick':
      return cfg([prm('aspect_ratio', 0.5, 4), unit('texture_mortar_width'), unit('texture_irregularity'),
        unit('texture_roughness'), unit('texture_bevel')], ['mortar', 'dark_brick', 'brick', 'highlight']);
    case 'Camouflage':
      return cfg([unit('texture_first_threshold'), unit('texture_second_threshold'), unit('texture_third_threshold'),
        distortion(), unit('texture_edge_softness', 3)], ['dark', 'forest', 'earth', 'sand']);
    case 'Cell':
      return cfg([unit('jitter'), unit('texture_border_width'), unit('glow'), distortion(), unit('variation')],
        ['background', 'cell', 'edge', 'highlight']);
    case 'Cloud':
      return cfg([unit('texture_coverage'), unit('softness'), unit('texture_detail'), distortion(), unit('density')],
        ['sky', 'shadow', 'light']);
    case 'Crack':
      return cfg([unit('width', 3), unit('density'), distortion(), unit('texture_depth'), unit('texture_branching')],
        ['surface', 'variation', 'crack', 'edge']);
    case 'Fabric':
      return cfg([prm('texture_horizontal_threads', 1, 64), prm('texture_vertical_threads', 1, 64),
        unit('texture_irregularity'), unit('texture_depth'), unit('texture_fuzz')],
        ['warp', 'weft', 'shadow', 'highlight']);
    case 'Foliage':
      return cfg([unit('density'), unit('texture_edge_softness'), unit('texture_veins'), unit('texture_lighting'),
        unit('variation')], ['shadow', 'dark_leaf', 'leaf', 'highlight']);
    case 'Honeycomb':
      return cfg([unit('texture_border_width', 3), unit('texture_bevel'), unit('texture_irregularity'), unit('fill'),
        unit('glow')], ['background', 'border', 'honey', 'highlight']);
    case 'Ice':
      return cfg([unit('texture_crack_width', 3), unit('texture_frost'), unit('texture_depth'), distortion(),
        unit('sparkle')], ['deep', 'ice', 'frost', 'crack']);
    case 'Lava':
      return cfg([distortion(), prm('texture_flow', 0, 4), unit('texture_detail'), unit('texture_crust'),
        unit('glow')], ['crust', 'lava', 'glow']);
    case 'Nebula':
      return cfg([prm('turbulence', 0, 64), unit('texture_cloud_density'), unit('texture_stars'), unit('glow'),
        contrast()], ['space', 'violet', 'blue', 'glow']);
    case 'Paper':
      return cfg([prm('texture_fiber_density', 1, 128), unit('texture_fiber_strength'), unit('grain'),
        unit('texture_stains'), unit('texture_roughness')], ['base', 'light', 'fiber', 'stain']);
    case 'Rust':
      return cfg([unit('texture_corrosion'), unit('texture_pitting'), unit('texture_flakes'), distortion(),
        contrast()], ['metal', 'dark_rust', 'rust', 'orange']);
    case 'Sand':
      return cfg([prm('texture_dune_frequency', 1, 32), prm('texture_wind_angle', 0, 6.28), unit('texture_ripples'),
        unit('grain'), contrast()], ['shadow', 'sand', 'light']);
    case 'Smoke':
      return cfg([prm('turbulence', 0, 64), unit('density'), prm('texture_wisps', 0, 5), contrast(),
        unit('texture_detail')], ['background', 'shadow', 'smoke']);
    case 'Stone':
      return cfg([unit('grain'), unit('texture_veins'), prm('texture_vein_scale', 0.001, 0.1, 3), distortion(),
        contrast()], ['dark', 'light', 'vein']);
    case 'Terrain':
      return cfg([unit('texture_water_level'), unit('texture_mountain_level'), unit('texture_erosion'),
        unit('texture_detail'), unit('texture_snow_level')], ['water', 'lowland', 'rock', 'snow']);
    case 'Topography':
      return cfg([prm('texture_line_count', 1, 32), unit('texture_line_thickness'), unit('texture_shading'),
        distortion(), contrast()], ['low', 'high', 'line']);
    case 'WaterRipple':
      return cfg([prm('frequency', 1, 48), distortion(), unit('texture_caustics'), unit('texture_depth'),
        unit('highlights')], ['deep', 'shallow', 'highlight']);
    case 'AdvancedWood':
      return cfg([prm('rings', 1, 32), unit('grain'), distortion(), prm('stretch', 1, 16), unit('contrast')],
        ['dark', 'light', 'pore']);
    case 'Grass':
      return cfg([prm('texture_blade_density', 0, 2), prm('texture_blade_length', 1, 100), prm('texture_wind', 0, 2),
        unit('texture_patchiness'), unit('highlights')], ['dirt', 'dark_grass', 'grass', 'tip']);
    case 'Dirt':
      return cfg([unit('texture_clumps'), unit('texture_moisture'), unit('texture_pebbles'),
        unit('texture_roughness'), unit('variation')], ['dark_earth', 'earth', 'dry', 'pebble']);
    case 'Leather':
      return cfg([unit('texture_wrinkles'), unit('texture_pores'), unit('grain'), unit('softness'),
        unit('shine', 3)], ['shadow', 'leather', 'light', 'pore']);
    case 'Concrete':
      return cfg([unit('texture_aggregate'), unit('texture_stains'), unit('texture_roughness'),
        unit('texture_cracks'), contrast()], ['dark', 'concrete', 'light', 'crack']);
    case 'Asphalt':
      return cfg([unit('texture_aggregate'), unit('texture_tar'), unit('texture_wear'), unit('texture_speckles'),
        contrast()], ['tar', 'asphalt', 'stone', 'dust']);
    case 'Moss':
      return cfg([unit('density'), unit('texture_fibers'), unit('texture_moisture'), unit('variation'),
        unit('texture_clumps')], ['soil', 'dark_moss', 'moss', 'tip']);
    case 'Fire':
      return cfg([prm('texture_flame_frequency', 1, 32), prm('turbulence', 0, 64), unit('texture_intensity'),
        unit('texture_smoke_amount'), unit('texture_detail')], ['background', 'red', 'orange', 'core']);
    case 'Aurora':
      return cfg([prm('texture_ribbons', 1, 32), distortion(), unit('glow'), unit('texture_stars'), contrast()],
        ['sky', 'green', 'cyan', 'violet']);
    case 'OilSlick':
      return cfg([prm('texture_bands', 1, 32), distortion(), unit('texture_iridescence'), unit('texture_darkness'),
        contrast()], ['dark', 'magenta', 'cyan', 'gold']);
    case 'Watercolor':
      return cfg([unit('texture_blooms'), unit('texture_pigment'), unit('texture_edges'), unit('texture_paper_amount'),
        unit('texture_diffusion')], ['paper', 'pigment', 'secondary', 'edge']);
    case 'AbstractFlow':
      return cfg([prm('frequency', 1, 32), distortion(), unit('texture_symmetry'), prm('texture_sharpness', 0, 3),
        unit('glow')], ['background', 'first', 'second', 'glow']);
    case 'Opal':
      return cfg([unit('texture_color_play'), unit('texture_milkiness'), prm('texture_bands', 1, 32), distortion(),
        unit('glow')], ['base', 'cyan', 'pink', 'gold']);
    case 'DamascusSteel':
      return cfg([prm('texture_layers', 1, 64), unit('texture_folding'), distortion(), unit('texture_polish'),
        contrast()], ['dark_steel', 'steel', 'light_steel', 'oxide']);
    case 'Lightning':
      return cfg([prm('texture_branches', 1, 32), prm('turbulence', 0, 64), unit('width', 3), unit('glow'),
        unit('texture_intensity')], ['background', 'halo', 'bolt', 'core']);
    case 'Velvet':
      return cfg([unit('texture_fibers'), prm('texture_direction', 0, 6.28), unit('softness'), unit('texture_sheen'),
        unit('texture_folds')], ['shadow', 'velvet', 'sheen', 'highlight']);
    case 'InkMarbling':
      return cfg([prm('texture_ribbons', 1, 32), prm('turbulence', 0, 64), unit('texture_feathering'),
        unit('texture_ink_balance'), contrast()], ['paper', 'blue_ink', 'red_ink', 'dark_ink']);
    case 'HolographicFoil':
      return cfg([prm('texture_spectrum', 1, 32), unit('texture_crinkles'), unit('texture_diffraction'),
        prm('angle', 0, 6.28), unit('shine')], ['silver', 'cyan', 'magenta', 'yellow']);
    case 'Bioluminescence':
      return cfg([unit('texture_veins'), unit('texture_branching'), prm('turbulence', 0, 64), unit('glow'),
        unit('texture_depth')], ['background', 'tissue', 'glow', 'core']);
    case 'CosmicVortex':
      return cfg([prm('texture_arms', 1, 16), prm('texture_twist', 0, 32), unit('turbulence'), unit('texture_stars'),
        unit('texture_core_glow')], ['space', 'blue', 'violet', 'core']);
    case 'LavaLamp':
      return cfg([prm('texture_blobs', 1, 16), unit('softness'), distortion(), unit('glow'), contrast()],
        ['background', 'first', 'second', 'glow']);
    case 'EventHorizon':
      return cfg([unit('texture_disk_tilt'), unit('texture_horizon_size'), unit('texture_disk_width', 3),
        unit('texture_lensing'), unit('texture_stars')], ['space', 'disk', 'hot', 'lens']);
    case 'FractalBloom':
      return cfg([prm('texture_petals', 1, 16), prm('texture_layers', 1, 16), prm('texture_curl', 0, 12),
        unit('texture_filigree'), unit('glow')], ['background', 'outer', 'inner', 'core']);
    case 'ChromaticTunnel':
      return cfg([prm('texture_depth', 1, 32), prm('texture_twist', 0, 16), prm('texture_facets', 1, 16),
        unit('texture_curvature'), unit('glow')], ['deep', 'cyan', 'magenta', 'light']);
    case 'EclipseCorona':
      return cfg([unit('texture_moon_size'), unit('texture_corona_size'), prm('texture_rays', 1, 64),
        unit('turbulence'), unit('texture_diamond_ring')], ['space', 'corona', 'hot', 'light']);
    case 'StrangeAttractor':
      return cfg([prm('texture_lobes', 1, 8), prm('texture_orbit_density', 1, 64), prm('texture_curvature', 0, 12),
        unit('texture_thickness', 3), unit('glow')], ['background', 'cold', 'warm', 'core']);
    case 'FerrofluidCrown':
      return cfg([prm('texture_spikes', 1, 32), unit('texture_spike_length'), unit('texture_body_size'),
        unit('texture_metallic'), unit('distortion')], ['background', 'shadow', 'metal', 'highlight']);
    case 'Supernova':
      return cfg([unit('texture_shock_radius'), unit('texture_shell_width', 3), unit('texture_ejecta'),
        unit('turbulence'), unit('texture_stars')], ['space', 'cloud', 'flame', 'core']);
    case 'Iris':
      return cfg([unit('texture_pupil_size'), unit('texture_iris_size'), prm('texture_fibers', 1, 96),
        unit('texture_color_variation'), unit('texture_catchlight')], ['background', 'outer', 'inner', 'gold']);
    case 'PeacockFeather':
      return cfg([unit('texture_eye_size'), prm('texture_barb_density', 1, 96), unit('texture_curvature'),
        unit('texture_iridescence'), unit('softness')], ['background', 'feather', 'blue', 'gold']);
    case 'NautilusShell':
      return cfg([prm('texture_turns', 1, 8), prm('texture_chambers', 1, 32), unit('texture_opening'),
        unit('texture_ridges'), unit('texture_pearlescence')], ['background', 'shadow', 'shell', 'pearl']);
    case 'RingedPlanet':
      return cfg([unit('texture_planet_size'), unit('texture_ring_tilt'), unit('texture_ring_width'),
        unit('texture_atmosphere'), unit('texture_stars')], ['space', 'shadow', 'planet', 'ring']);
    case 'Geode':
      return normalized('texture_bands', 'distortion', 'texture_crystal_sharpness', 'sparkle');
    case 'PrismaticLight':
      return normalized('texture_facets', 'dispersion', 'texture_beam_sharpness', 'bloom');
    case 'StainedGlass':
      return normalized('texture_cells', 'texture_irregularity', 'texture_lead_sharpness', 'glow');
    case 'KelpForest':
      return normalized('density', 'current', 'texture_depth_sharpness', 'texture_light_rays');
    case 'FrostFern':
      return normalized('texture_branches', 'texture_branching', 'texture_crystal_sharpness', 'texture_frost_glow');
    case 'LiquidCrystal':
      return normalized('texture_domains', 'dispersion', 'texture_boundary_sharpness', 'shine');
    case 'DragonScales':
      return normalized('texture_scale_density', 'texture_curvature', 'texture_rim_sharpness', 'texture_iridescence');
    case 'FireflySwarm':
      return normalized('density', 'texture_drift', 'texture_trail_sharpness', 'glow');
    case 'Mycelium':
      return normalized('texture_network_density', 'texture_branching', 'texture_fiber_sharpness', 'glow');
    case 'Kintsugi':
      return normalized('texture_crack_density', 'texture_irregularity', 'texture_gold_sharpness', 'texture_metallic');
    case 'CarbonFiber':
      return normalized('texture_weave_density', 'texture_twill', 'texture_fiber_sharpness', 'texture_sheen');
    case 'CircuitBoard':
      return normalized('texture_trace_density', 'texture_routing', 'texture_trace_sharpness', 'texture_emission');
    case 'SoapFilm':
      return normalized('texture_bands', 'texture_flow', 'texture_film_sharpness', 'shine');
    case 'MoireGuilloche':
      return normalized('frequency', 'offset', 'texture_line_sharpness', 'glow');
    case 'SnakeSkin':
      return normalized('texture_scale_density', 'texture_irregularity', 'texture_rim_sharpness', 'texture_sheen');
    case 'Terrazzo':
      return normalized('texture_chip_density', 'variation', 'texture_chip_sharpness', 'texture_polish');
    case 'GalaxyFilaments':
      return normalized('texture_filament_density', 'turbulence', 'texture_filament_sharpness', 'texture_star_glow');
    case 'VolcanicObsidian':
      return normalized('texture_facets', 'texture_fracturing', 'texture_edge_sharpness', 'texture_lava_glow');
    case 'MotherboardHeatmap':
      return normalized('texture_trace_density', 'texture_heat_spread', 'texture_trace_sharpness',
        'texture_heat_glow');
    case 'MicroscopicDiatoms':
      return normalized('texture_colony_density', 'texture_shell_variation', 'texture_pore_sharpness',
        'texture_luminescence');
    case 'ReactionDiffusion':
      return normalized('texture_pattern_scale', 'feedback', 'texture_edge_sharpness', 'glow');
    case 'CoralGrowth':
      return normalized('texture_branch_density', 'texture_growth_bias', 'texture_edge_sharpness', 'glow');
    case 'SlimeMold':
      return normalized('texture_trail_density', 'texture_chemotaxis', 'texture_trail_sharpness', 'glow');
    case 'DendriticCrystal':
      return normalized('texture_branch_count', 'texture_branching', 'texture_crystal_sharpness', 'glow');
    case 'ElectricArcField':
      return normalized('texture_arc_count', 'turbulence', 'texture_arc_sharpness', 'glow');
    case 'CloudChamber':
      return normalized('texture_track_density', 'texture_deflection', 'texture_track_sharpness', 'glow');
    case 'TurbulentInk':
      return normalized('texture_ribbon_density', 'turbulence', 'texture_edge_sharpness', 'texture_bleed');
    case 'CellularEmbryo':
      return normalized('texture_embryo_density', 'texture_morphology', 'texture_membrane_sharpness', 'glow');
    case 'NeuralGarden':
      return normalized('texture_neuron_density', 'texture_branching', 'texture_fiber_sharpness', 'glow');
    case 'MagneticField':
      return normalized('texture_line_density', 'texture_pole_distortion', 'texture_line_sharpness', 'glow');
    case 'RiverDelta':
      return normalized('texture_channel_density', 'texture_erosion', 'texture_channel_sharpness',
        'texture_water_glow');
    case 'LichenColony':
      return normalized('texture_colony_density', 'texture_spread', 'texture_edge_sharpness', 'texture_moisture');
    case 'BacterialCulture':
      return normalized('texture_colony_density', 'texture_growth_variation', 'texture_membrane_sharpness', 'glow');
    case 'FluidVorticity':
      return normalized('texture_vortex_density', 'turbulence', 'texture_ridge_sharpness', 'glow');
    case 'CrystalGrowth':
      return normalized('texture_crystal_density', 'texture_anisotropy', 'texture_facet_sharpness', 'glow');
    case 'GalacticWeb':
      return normalized('texture_node_density', 'texture_gravity_warp', 'texture_filament_sharpness', 'glow');
    case 'VeinedLeaf':
      return normalized('texture_vein_density', 'texture_curvature', 'texture_vein_sharpness', 'texture_translucency');
    case 'PorousSponge':
      return normalized('texture_pore_density', 'texture_irregularity', 'texture_pore_sharpness', 'texture_moisture');
    case 'RainOnGlass':
      return normalized('texture_drop_density', 'texture_streaking', 'texture_drop_sharpness', 'texture_refraction');
    case 'EmberField':
      return normalized('texture_ember_density', 'texture_updraft', 'texture_ember_sharpness', 'glow');
    case 'QuantumFoam':
      return normalized('texture_bubble_density', 'texture_uncertainty', 'texture_boundary_sharpness', 'glow');
    case 'ChladniPlate':
      return normalized('texture_mode_count', 'texture_asymmetry', 'texture_line_sharpness', 'texture_metallic');
    case 'CymaticRosette':
      return normalized('texture_petal_count', 'texture_resonance', 'texture_ridge_sharpness', 'glow');
    case 'LichtenbergFigure':
      return normalized('texture_branch_count', 'texture_branching', 'texture_arc_sharpness', 'glow');
    case 'Quasicrystal':
      return normalized('texture_symmetry', 'texture_phase_warp', 'texture_ridge_sharpness', 'glow');
    case 'Mandelbrot':
      return normalized('texture_iteration_detail', 'texture_center_offset', 'texture_boundary_sharpness', 'glow');
    case 'BurningShip':
      return normalized('texture_iteration_detail', 'texture_center_offset', 'texture_boundary_sharpness', 'glow');
    case 'JuliaSet':
      return normalized('iterations', 'texture_constant_phase', 'texture_filament_sharpness', 'glow');
    case 'KaleidoscopeCrystal':
      return normalized('texture_segments', 'texture_fold_warp', 'texture_facet_sharpness', 'glow');
    case 'SpectralPrism':
      return normalized('texture_facet_count', 'texture_refraction', 'texture_edge_sharpness', 'bloom');
    case 'TopologicalKnot':
      return normalized('texture_turns', 'texture_twist', 'texture_tube_sharpness', 'glow');
    case 'XRayBotanical':
      return normalized('texture_leaf_density', 'texture_curvature', 'texture_vein_sharpness', 'texture_luminescence');
    case 'Chromatophore':
      return normalized('texture_cell_density', 'texture_pulse_phase', 'texture_cell_sharpness', 'texture_iridescence');
    case 'BiomechanicalTissue':
      return normalized('texture_rib_density', 'texture_tension', 'texture_ridge_sharpness', 'texture_wet_sheen');
    case 'GildedFiligree':
      return normalized('texture_curl_density', 'texture_ornament', 'texture_line_sharpness', 'texture_metallic');
    case 'AncientRunes':
      return normalized('texture_glyph_density', 'texture_erosion', 'texture_stroke_sharpness', 'glow');
    case 'SolarGranulation':
      return normalized('texture_granule_density', 'texture_convection', 'texture_edge_sharpness', 'texture_heat_glow');
    case 'LunarEjecta':
      return normalized('texture_crater_density', 'texture_ray_length', 'texture_rim_sharpness', 'texture_albedo');
    case 'OceanCurrents':
      return normalized('texture_current_density', 'texture_curl', 'texture_stream_sharpness', 'glow');
    case 'InkWashMountains':
      return normalized('texture_ridge_count', 'texture_mist', 'texture_ridge_sharpness', 'texture_paper_glow');
    case 'NeonCity':
      return normalized('texture_building_density', 'texture_perspective', 'texture_edge_sharpness',
        'texture_neon_glow');
    case 'PhyllotaxisBloom':
      return normalized('texture_seed_density', 'texture_spiral_angle', 'texture_seed_sharpness', 'glow');
    case 'SierpinskiTriangle':
      return normalized('texture_depth', 'rotation', 'texture_edge_sharpness', 'glow');
    case 'ApollonianGasket':
      return normalized('texture_recursion', 'texture_curvature', 'texture_boundary_sharpness', 'glow');
    case 'HyperbolicTiling':
      return normalized('texture_polygon_sides', 'texture_curvature', 'texture_edge_sharpness', 'glow');
    case 'MoebiusWeave':
      return normalized('texture_band_count', 'texture_twist', 'texture_edge_sharpness', 'texture_sheen');
    case 'RorschachInkblot':
      return normalized('texture_lobe_count', 'texture_symmetry', 'texture_edge_sharpness', 'texture_bleed');
    case 'SeismicInterference':
      return normalized('texture_source_count', 'phase', 'texture_ridge_sharpness', 'glow');
    case 'RayleighBenard':
      return normalized('texture_cell_density', 'texture_convection', 'texture_edge_sharpness', 'texture_heat_glow');
    case 'OrigamiFacets':
      return normalized('texture_fold_density', 'texture_asymmetry', 'texture_crease_sharpness', 'texture_sheen');
    default:
      return normalized('texture_fiber_density', 'texture_bend', 'texture_core_sharpness', 'glow');
  }
}
