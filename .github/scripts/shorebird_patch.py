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
ins=("subprocess.run([GIT_CMD,'fetch','--depth','1','origin','"+BASE+"'],cwd=clonedir,check=True)\n"
     "        subprocess.run([GIT_CMD,'checkout','FETCH_HEAD'],cwd=clonedir,check=True)\n"
     "        subprocess.run([GIT_CMD,'apply',os.path.join(SCRIPT_DIR,'shorebird_8399_runtime.patch')],cwd=clonedir,check=True)\n")
assert marker in s, 'marker missing'
s=s.replace(marker,ins+marker,1)
p.write_text(s)
print('shorebird patch script done')

# lldb backtrace diagnostics on blutter binary failure (SIGBUS etc.)
p=pathlib.Path('blutter/blutter.py'); s=p.read_text()
old="subprocess.run([input.blutter_file, '-i', input.libapp_path, '-o', input.outdir], check=True)"
new=("r=subprocess.run([input.blutter_file, '-i', input.libapp_path, '-o', input.outdir])\n"
"    if r.returncode != 0:\n"
"        print(f'blutter binary failed rc={r.returncode}; rerunning under lldb for backtrace', flush=True)\n"
"        subprocess.run(['lldb','--batch','-o','process handle SIGBUS -n true -p true -s true','-o','process handle SIGSEGV -n true -p true -s true','-o','run','-o','bt all','-o','register read','-o','disassemble --pc','-o','image list','--',input.blutter_file,'-i',input.libapp_path,'-o',input.outdir])\n"
"        raise SystemExit(r.returncode)")
print('lldb patch found', old in s)
s=s.replace(old,new,1); p.write_text(s)
print('lldb diagnostics patched')

# diagnostic: print ObjectPool entry_bits on unknown entry type
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text()
s=s.replace("'shorebird_8399_runtime.patch')],cwd=clonedir,check=True)","'shorebird_8399_runtime.patch')],cwd=clonedir,check=True)\n        subprocess.run(['python3','-c',\"import pathlib; q=pathlib.Path('runtime/vm/app_snapshot.cc'); t=q.read_text(); a,b=t.split('LinkNativeCallEntry',1);import re; a=re.sub('FATAL..Unexpected snapshot behavior.*snapshot_behavior.;','entry.raw_value_=0; continue;',a); qq=chr(34); a=a.replace('pool->untag()->entry_bits()[j] = entry_bits;','pool->untag()->entry_bits()[j] = entry_bits; if(j<30||j>26600) fprintf(stderr,'+qq+'E j=%lld bits=%d pos=%lld len=%lld'+chr(92)+'n'+qq+',(long long)j,(int)entry_bits,(long long)d.Position(),(long long)length); if((entry_bits>>5)>=5){ const uint8_t* pp=d.AddressOfCurrentPosition(); fprintf(stderr,'+qq+'RAW j=%lld bits=%d pos=%lld bytes='+qq+',(long long)j,(int)entry_bits,(long long)d.Position()); for(int k=0;k<32;k++) fprintf(stderr,'+qq+' %02x'+qq+',pp[k]); fprintf(stderr,'+qq+chr(92)+'n'+qq+');  }'); a=a.replace('entry.raw_value_=0; continue;','fprintf(stderr,'+qq+'SB j=%lld len=%lld bits=%d'+chr(92)+'n'+qq+',(long long)j,(long long)length,(int)entry_bits); entry.raw_value_=0; continue;'); b=b.replace('UNREACHABLE();','entry.raw_obj_=d.ReadRef(); break;',1);t=a+'LinkNativeCallEntry'+b;b=b.replace('entry.raw_obj_=d.ReadRef(); break;','fprintf(stderr,'+qq+'T4 j=%lld len=%lld bits=%d'+chr(92)+'n'+qq+',(long long)j,(long long)length,(int)entry_bits); entry.raw_obj_=d.ReadRef(); break;'); q.write_text(t)\"],cwd=clonedir,check=True)")
p.write_text(s)
print('entry_bits diag patched', 'entry_bits' in s)

# cluster boundary diagnostics
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text()
cl="import pathlib as _p\n_f=_p.Path(clonedir)/'runtime/vm/app_snapshot.cc';_s=_f.read_text()\n_s=_s.replace('clusters_[i]->ReadFill(this);','fprintf(stderr,\"CLF i=%lld pos=%lld\\n\",(long long)i,(long long)Position());clusters_[i]->ReadFill(this);fprintf(stderr,\"CLFDONE i=%lld pos=%lld\\n\",(long long)i,(long long)Position());',1)\n_s=_s.replace('clusters_[i]->ReadAlloc(this);','fprintf(stderr,\"CLA i=%lld pos=%lld\\n\",(long long)i,(long long)Position());clusters_[i]->ReadAlloc(this);fprintf(stderr,\"CLADONE i=%lld pos=%lld\\n\",(long long)i,(long long)Position());',1)\n_f.write_text(_s)\n"
cl=cl.replace(chr(92)+'n',' ').replace('Position()','position()'); cl='        '+cl.replace(chr(10),chr(10)+'        '); s=s.replace(marker,cl+marker,1); p.write_text(s)
print('cluster diag patched')

# EH diagnostics
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text()
eh="import pathlib as _p\n_f=_p.Path(clonedir)/'runtime/vm/app_snapshot.cc';_s=_f.read_text()\n_s=_s.replace('const intptr_t packed_fields = d.ReadUnsigned();','const intptr_t packed_fields = d.ReadUnsigned();fprintf(stderr,\"EH id=%lld packed=%lld pos=%lld \",(long long)id,(long long)packed_fields,(long long)d.Position());',1)\n_s=_s.replace('static_cast<ArrayPtr>(d.ReadRef());','static_cast<ArrayPtr>(d.ReadRef());fprintf(stderr,\"EHHT id=%lld len=%lld pos=%lld \",(long long)id,(long long)length,(long long)d.Position());',1)\n_s=_s.replace('d->AssignRef(d->Allocate(ExceptionHandlers::InstanceSize(length)));','fprintf(stderr,\"EHA i=%lld len=%lld pos=%lld \",(long long)i,(long long)length,(long long)d->position());d->AssignRef(d->Allocate(ExceptionHandlers::InstanceSize(length)));',1)\n_f.write_text(_s)\n"
eh='        '+eh.replace(chr(10),chr(10)+'        '); s=s.replace(marker,eh+marker,1); p.write_text(s)
print('EH diag patched')

# move EH diag into cluster block
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text(); s=s.replace(eh,'',1)
_ehl=chr(10).join(eh.splitlines()[2:-1])+chr(10)
s=s.replace('        _f.write_text(_s)',_ehl+'        _f.write_text(_s)',1); p.write_text(s)
print('EH diag moved')


# diag2 fix EHHT anchor, cluster names, EH raw, pool tail raw
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text()
dg="import pathlib as _p\n_f=_p.Path(clonedir)/'runtime/vm/app_snapshot.cc';_s=_f.read_text()\n_s=_s.replace('fprintf(stderr,\"CLF i=%lld pos=%lld \",(long long)i,(long long)position());','fprintf(stderr,\"CLF i=%lld name=%s pos=%lld \",(long long)i,clusters_[i]->name(),(long long)position());',1)\n_s=_s.replace('fprintf(stderr,\"CLA i=%lld pos=%lld \",(long long)i,(long long)position());','fprintf(stderr,\"CLA i=%lld name=%s pos=%lld \",(long long)i,clusters_[i]->name(),(long long)position());',1)\n_s=_s.replace('fprintf(stderr,\"EHHT id=%lld len=%lld pos=%lld \",(long long)id,(long long)length,(long long)d.Position());','',1)\n_a,_b=_s.split('class ExceptionHandlersDeserializationCluster',1)\n_b=_b.replace('const intptr_t packed_fields = d.ReadUnsigned();','if(id<start_index_+3){const uint8_t* pp=d.AddressOfCurrentPosition();fprintf(stderr,\"EHRAW id=%lld pos=%lld bytes=\",(long long)id,(long long)d.Position());for(int k=0;k<48;k++)fprintf(stderr,\" %02x\",pp[k]);fprintf(stderr,\" \");}const intptr_t packed_fields = d.ReadUnsigned();',1)\n_b=_b.replace('static_cast<ArrayPtr>(d.ReadRef());','static_cast<ArrayPtr>(d.ReadRef());fprintf(stderr,\"EHHT id=%lld len=%lld pos=%lld \",(long long)id,(long long)length,(long long)d.Position());',1)\n_s=_a+'class ExceptionHandlersDeserializationCluster'+_b\n_s=_s.replace('pool->untag()->entry_bits()[j] = entry_bits;','pool->untag()->entry_bits()[j] = entry_bits;if(j==26680){const uint8_t* pp=d.AddressOfCurrentPosition();fprintf(stderr,\"POOLTAIL j=%lld pos=%lld bytes=\",(long long)j,(long long)d.Position());for(int k=0;k<900;k++)fprintf(stderr,\" %02x\",pp[k]);fprintf(stderr,\" \");}',1)\n_f.write_text(_s)\n"
dg='        '+dg.replace(chr(10),chr(10)+'        '); s=s.replace(marker,dg+marker,1); p.write_text(s)
print('diag2 patched')


# move diag2 into cluster block
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text(); s=s.replace(dg,'',1)
_dgl=chr(10).join(dg.splitlines()[2:-1])+chr(10)
s=s.replace('        _f.write_text(_s)',_dgl+'        _f.write_text(_s)',1); p.write_text(s)
print('diag2 moved')


# fix3 pool cap 26719 and EH outer unsigned
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text()
fx="import pathlib as _p\n_f=_p.Path(clonedir)/'runtime/vm/app_snapshot.cc';_s=_f.read_text()\n_a,_b=_s.split('class ObjectPoolDeserializationCluster',1)\n_b=_b.replace('for (intptr_t j = 0; j < length; j++) {','for (intptr_t j = 0; j < length && j < 26719; j++) {',1)\n_s=_a+'class ObjectPoolDeserializationCluster'+_b\n_a,_b=_s.split('class ExceptionHandlersDeserializationCluster',1)\n_b=_b.replace('info.outer_try_index = d.Read<int16_t>();','info.outer_try_index = d.ReadUnsigned();',1)\n_s=_a+'class ExceptionHandlersDeserializationCluster'+_b\n_f.write_text(_s)\n"
fx='        '+fx.replace(chr(10),chr(10)+'        '); s=s.replace(marker,fx+marker,1); p.write_text(s)
print('fix3 patched')

# move fix3 into cluster block
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text(); s=s.replace(fx,'',1)
_fxl=chr(10).join(fx.splitlines()[2:-1])+chr(10)
s=s.replace('        _f.write_text(_s)',_fxl+'        _f.write_text(_s)',1); p.write_text(s)
print('fix3 moved')


# IST raw diagnostics
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text()
ist="import pathlib as _p\n_f=_p.Path(clonedir)/'runtime/vm/app_snapshot.cc';_s=_f.read_text()\n_s=_s.replace('FATAL(\"Unsupported nonempty indirect static call table: %\" Pd,','{const uint8_t* pp=d->AddressOfCurrentPosition();fprintf(stderr,\"IST count=%lld pos=%lld bytes=\",(long long)indirect_static_call_count,(long long)d->position());for(int k=0;k<512;k++)fprintf(stderr,\" %02x\",pp[k]);fprintf(stderr,\" \");}FATAL(\"Unsupported nonempty indirect static call table: %\" Pd,',1)\n_f.write_text(_s)\n"
ist='        '+ist.replace(chr(10),chr(10)+'        '); s=s.replace(marker,ist+marker,1); p.write_text(s)
print('IST diag patched')

# move IST diag into cluster block
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text(); s=s.replace(ist,'',1)
_istl=chr(10).join(ist.splitlines()[2:-1])+chr(10)
s=s.replace('        _f.write_text(_s)',_istl+'        _f.write_text(_s)',1); p.write_text(s)
print('IST diag moved')


# fix4 consume indirect static call table entries
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text()
f4="import pathlib as _p, re as _re\n_f=_p.Path(clonedir)/'runtime/vm/app_snapshot.cc';_s=_f.read_text()\n_s=_re.sub(r'FATAL\(\"Unsupported nonempty indirect static call table:[^;]*;','for(intptr_t i=0;i<indirect_static_call_count;i++){intptr_t v=d->ReadUnsigned();if(i<5||i>indirect_static_call_count-3)fprintf(stderr,\"ISTE i=%lld v=%lld pos=%lld \",(long long)i,(long long)v,(long long)d->position());}fprintf(stderr,\"ISTDONE pos=%lld \",(long long)d->position());',_s,count=1)\n_f.write_text(_s)\n"
f4='        '+f4.replace(chr(10),chr(10)+'        '); s=s.replace(marker,f4+marker,1); p.write_text(s)
print('fix4 patched')

# move fix4 into cluster block
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text(); s=s.replace(f4,'',1)
_f4l=chr(10).join(f4.splitlines()[2:-1])+chr(10)
s=s.replace('        _f.write_text(_s)',_f4l+'        _f.write_text(_s)',1); p.write_text(s)
print('fix4 moved')


# fix5 import re before fix4 use
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text(); s=s.replace('        _s=_re.sub','        import re as _re\n        _s=_re.sub',1); p.write_text(s)
print('fix5 re import')


# fix6 normalize pool entry type 4/5/6 to tagged object
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text()
f6="import pathlib as _p\n_f=_p.Path(clonedir)/'runtime/vm/app_snapshot.cc';_s=_f.read_text()\n_a,_b=_s.split('class ObjectPoolDeserializationCluster',1)\n_b=_b.replace('pool->untag()->entry_bits()[j] = entry_bits;','pool->untag()->entry_bits()[j] = entry_bits;if((entry_bits&15)>=4&&(entry_bits&15)<=6)pool->untag()->entry_bits()[j]=(entry_bits&240)|1;',1)\n_s=_a+'class ObjectPoolDeserializationCluster'+_b\n_f.write_text(_s)\n"
f6='        '+f6.replace(chr(10),chr(10)+'        '); s=s.replace(marker,f6+marker,1); p.write_text(s)
print('fix6 patched')

# move fix6 into cluster block
p=pathlib.Path('blutter/dartvm_fetch_build.py'); s=p.read_text(); s=s.replace(f6,'',1)
_f6l=chr(10).join(f6.splitlines()[2:-1])+chr(10)
s=s.replace('        _f.write_text(_s)',_f6l+'        _f.write_text(_s)',1); p.write_text(s)
print('fix6 moved')


# fix7 DartApp unknown pool entry as tagged object
p=pathlib.Path('blutter/blutter/src/DartApp.cpp'); s=p.read_text(); s=s.replace('throw std::runtime_error("Unknown Object Pool entry type");','obj = pool.ObjectAt(i); walkObject(obj);'); p.write_text(s)
print('fix7 DartApp patched')

# fix8 unknown pool type placeholder
for _fn,_rep in [('blutter/blutter/src/DartDumper.cpp','return std::format("[pp+{:#x}] UNKNOWN_POOL_TYPE_{}", offset, (int)objType);'),('blutter/blutter/src/CodeAnalyzer_arm64.cpp','return new VarValue(dart::kFunctionCid, false);')]:
 _p=pathlib.Path(_fn); _s=_p.read_text(); _old='throw std::runtime_error(std::format("unknown pool object type: {}", (int)objType).c_str());'; print('fix8',_fn,_old in _s); _p.write_text(_s.replace(_old,_rep))
print('fix8 done')

# fix9 null stub/function reference guard in VarValue.h
p=pathlib.Path('blutter/blutter/src/VarValue.h'); s=p.read_text(); s2=re.sub(r'(\w+)\.Address\(\)',r'(&\1 ? \1.Address() : 0)',s); print('fix9 changed',s2!=s); p.write_text(s2)

# fix10 VarUnlinkedCall ToString constant, VarInstance null cls guard
p=pathlib.Path('blutter/blutter/src/VarValue.h'); s=p.read_text(); s=re.sub(r'return std::format\("UnlinkedCall_[^;]+;','return "UnlinkedCall";',s); s=s.replace('return cls->Id();','return cls ? cls->Id() : dart::kInstanceCid;'); s=s.replace('cls->Name()','cls ? cls->Name() : "null"'); print('fix10 done'); p.write_text(s)
