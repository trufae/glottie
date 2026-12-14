tests = [
  'test_json',
  'test_inflate',
  'test_render',
  'test_meta',
]

foreach name : tests
  exe = executable(name,
    name + '.vala',
    dependencies: tvg_deps,
    link_with: libtvg,
    include_directories: tvg_inc,
  )
  test(name, exe, workdir: meson.current_source_dir())
endforeach
