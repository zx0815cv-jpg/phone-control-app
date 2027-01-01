import pathlib, re, urllib.request
PATCH_URL='https://raw.githubusercontent.com/ada-l0velace/blutter/9d7612bae6aab017dee036018f71d9431753238b/scripts/shorebird_8399_runtime.patch'
BASE='d684a576a6aa954ae107a03b2b4e1d61c3bebe93'
data=urllib.request.urlopen(PATCH_URL).read()
pathlib.Path('blutter/shorebird_8399_runtime.patch').write_bytes(data)
print('shorebird patch bytes',len(data))
p=pathlib.Path('blutter/blutter/src/DartLoader.cpp'); s=p.read_text()
s2=re.sub(r'#if DART_VERSION_INT >= 31200.*?#endif','init_params.vm_snapshot_data = vm_snapshot_data;\n  init_params.vm_snapshot_instructions = vm_snapshot_instructions;',s,flags=re.S)
print('DartLoader changed',s2!=s); p.write_text(s2)
p=pathlib.Path('blutter/scripts/CMakeLists.txt'); s=p.read_text()
s=s.replace('DART_PRECOMPILED_RUNTIME','DART_PRECOMPILED_RUNTIME BLUTTER_SHOREBIRD_8399=1',1); p.write_text(s)
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text()
s=s.replace("os_name != 'ios'",'True')
s=s.replace("'clone', '-b', info.version,","'clone',")
marker='# delete some unnecessary files'
ins=("    subprocess.run([GIT_CMD,'fetch','--depth','1','origin','"+BASE+"'],cwd=clonedir,check=True)\n"
     "    subprocess.run([GIT_CMD,'checkout','FETCH_HEAD'],cwd=clonedir,check=True)\n"
     "    subprocess.run([GIT_CMD,'apply',os.path.join(SCRIPT_DIR,'shorebird_8399_runtime.patch')],cwd=clonedir,check=True)\n")
assert marker in s, 'marker missing'
s=s.replace(marker,ins+marker,1)
p.write_text(s)
print('shorebird patch script done')
