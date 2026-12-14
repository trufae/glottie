project('glottie', ['vala', 'c'], version: '0.1.0',
  meson_version: '>= 0.59',
  default_options: ['warning_level=2', 'optimization=2'])

glib_dep = dependency('glib-2.0', version: '>= 2.50')
gobject_dep = dependency('gobject-2.0', version: '>= 2.50')
math_dep = meson.get_compiler('c').find_library('m', required: false)

if host_machine.system() == 'darwin'
  # The Swift host app needs a static link; keep the library itself plain C.
endif

subdir('src')
subdir('tests')
