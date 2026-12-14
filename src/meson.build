lib_sources = files(
  'util.vala',
  'json.vala',
  'checksum.vala',
  'inflate.vala',
  'png.vala',
  'model.vala',
  'parser.vala',
  'raster.vala',
  'painter.vala',
  'renderer.vala',
  'meta.vala',
)

glottie_deps = [glib_dep, gobject_dep, math_dep]

glottie = library('glottie',
  lib_sources,
  dependencies: glottie_deps,
  vala_header: 'glottie.h',
  vala_vapi: 'glottie.vapi',
  install: false,
)

glottie_inc = include_directories('.')

executable('glottie',
  'main.vala',
  dependencies: glottie_deps,
  link_with: glottie,
  include_directories: glottie_inc,
  install: false,
)
