tests = [
  'test_json',
  'test_inflate',
  'test_render',
  'test_meta',
]

foreach name : tests
  exe = executable(name,
    name + '.vala',
    dependencies: glottie_deps,
    link_with: glottie,
    include_directories: glottie_inc,
  )
  test(name, exe, workdir: meson.current_source_dir())
endforeach
