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

tvg_deps = [glib_dep, gobject_dep, math_dep]

libtvg = library('tvg',
  lib_sources,
  dependencies: tvg_deps,
  vala_header: 'libtvg.h',
  vala_vapi: 'libtvg.vapi',
  install: false,
)

tvg_inc = include_directories('.')

executable('tvg',
  'main.vala',
  dependencies: tvg_deps,
  link_with: libtvg,
  include_directories: tvg_inc,
  install: false,
)
