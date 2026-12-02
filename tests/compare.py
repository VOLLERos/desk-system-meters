#!/usr/bin/env python3
"""Run entirely on this Mac. Store only aggregate counters and the generated yes process."""
import argparse
import concurrent.futures
import datetime
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import socket
import statistics
import subprocess as sp
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / '系统仪表.app/Contents/MacOS/MenuPulse'
PAYLOAD = 64 * 1024**2
env = {**os.environ, 'LC_ALL': 'C'}
def run(*cmd):
    return sp.check_output(cmd, text=True, env=env)

def vm():
    raw = run('/usr/bin/vm_stat')
    page = int(re.search(r'page size of (\d+)', raw)[1])
    v = {k.strip('"'): int(n) for k, n in re.findall(r'^([^:\n]+):\s*(\d+)\.', raw, re.M)}
    used = sum(v[k] for k in ('Pages active','Pages inactive','Pages speculative','Pages wired down','Pages occupied by compressor'))
    return {k: n*page for k,n in {'used': used-v['Pages purgeable']-v['File-backed pages'],
                                  'wired':v['Pages wired down'],'compressed':v['Pages occupied by compressor']}.items()}

def interface():
    row = next(l.split() for l in run('/usr/sbin/netstat','-ibn','-I','lo0').splitlines() if '<Link#' in l)
    return [int(row[5]),int(row[8])]

def disk(names):
    lines = run('/usr/sbin/iostat','-Id',*names).splitlines()
    return sum(float(i) * 1024**2 for i in lines[-1].split()[2::3])

def reference(names):
    started = time.time()
    n = interface()
    d = disk(names)
    m = vm()
    capacity = run('/bin/df','-k','/System/Volumes/Data').splitlines()[-1].split()
    batt = run('/usr/bin/pmset','-g','batt')
    gpu = plistlib.loads(sp.check_output(['/usr/sbin/ioreg','-r','-c','IOAccelerator','-d','1','-a']))
    swap = float(re.search(r'used =\s*([\d.]+)M',run('/usr/sbin/sysctl','vm.swapusage'))[1])
    return {'start':started,'end':time.time(),'lo0':n,'disk_bytes':d,'vm':m,'df_total':int(capacity[1])*1024,'df_free':int(capacity[3])*1024,
            'battery_percent':int(re.search(r'(\d+)%',batt)[1]), 'ac':"'AC Power'" in batt,
            'gpu':gpu[0]['PerformanceStatistics']['Device Utilization %'],'swap':round(swap*1024**2)}

def transfer(folder):
    start = time.time()
    data = folder / 'instrument-load.bin'
    h = hashlib.sha256()
    with data.open('wb') as f:
        for _ in range(PAYLOAD//(1024**2)):
            block = os.urandom(1024**2)
            h.update(block); f.write(block)
        f.flush()
        # F_FULLFSYNC requests delivery to hardware, including filesystem write-back.
        import fcntl
        fcntl.fcntl(f.fileno(),fcntl.F_FULLFSYNC)
    received = hashlib.sha256()
    with socket.socket() as listener:
        listener.bind(('127.0.0.1',0)); listener.listen(1); listener.settimeout(10)
        def send():
            with socket.create_connection(listener.getsockname(),timeout=10) as c, data.open('rb') as f:
                c.sendfile(f)
        with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
            sender = pool.submit(send)
            with listener.accept()[0] as conn:
                conn.settimeout(10)
                while block := conn.recv(256*1024): received.update(block)
            sender.result(timeout=10)
    assert received.digest() == h.digest()
    return {'start':start,'end':time.time(),'bytes':PAYLOAD,'sha256':h.hexdigest(),'verified':True}

def compare(output):
    (ROOT/'.build').mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=ROOT/'.build') as tmp:
        tmp = Path(tmp)
        run('xcrun','swiftc','-O',str(ROOT/'tests/MetalLoad.swift'),'-o',str(tmp/'gpu-load'))
        children = []
        def spawn(*cmd, **kw):
            p = sp.Popen(cmd,env=env,**kw); children.append(p); return p
        points, refs = [], []
        with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool:
            try:
                top = spawn('/usr/bin/top','-l','10','-s','1','-n','0',stdout=sp.PIPE,text=True)
                sampler = spawn(str(APP),'--sample','12','1',stdout=sp.PIPE,text=True)
                for i, line in enumerate(sampler.stdout):
                    s = json.loads(line)
                    names = sorted(s['disks'])
                    refs.append(reference(names))
                    points.append({'t':s['timestamp'],'elapsed':s.get('elapsed'),'cpu':s['user']+s['system'] if 'user' in s else None,
                        'yes':max((p['percent'] for p in s['topCPU'] if p['name']=='yes'),default=None),
                        'gpu':s.get('gpu'),'memory':s['memory'],'disk_read':sum(v['received'] for v in s['disks'].values()),
                        'disk_write':sum(v['sent'] for v in s['disks'].values()),'disk_names':names,'lo0':s['interfaces']['lo0'],'volume_total':s['volumeTotal'],'volume_free':s['volumeFree'],'volume_available':s.get('volumeAvailable'),
                        'percent':s['battery']['percent'],'ac':s['battery']['pluggedIn'],'temps':[s.get('cpuTemp'),s.get('gpuTemp'),s['battery'].get('celsius')],'fans':s['fans']})
                    if i==1:
                        load_start=time.time()
                        loads=[spawn('/usr/bin/yes',stdout=sp.DEVNULL) for _ in range(3)]
                        gpu=spawn(str(tmp/'gpu-load'),stdout=sp.PIPE,text=True)
                    if i==3: sent=pool.submit(transfer,tmp)
                    if i==9:
                        for p in loads: p.terminate(); p.wait(timeout=4)
                        load_end=time.time()
                assert sampler.wait(timeout=4)==0
                top_out=top.communicate(timeout=8)[0]
                gpu_out=gpu.communicate(timeout=8)[0].strip()
                assert gpu.returncode == top.returncode == 0
                movement=sent.result(timeout=10)
            finally:
                for p in children:
                    if p.poll() is None: p.kill()
                    p.wait()
    top_times = [datetime.datetime.strptime(t,"%Y/%m/%d %H:%M:%S").timestamp()
                 for t in re.findall(r"^\d{4}/\d\d/\d\d \d\d:\d\d:\d\d",top_out,re.M)]
    top_busy=[100-float(x) for x in re.findall(r'([\d.]+)% idle',top_out)][1:]
    assert len(top_busy) == len(top_times)-1 and len(top_busy) >= 5
    common = (max(load_start, top_times[0], points[0]['t']), min(load_end,top_times[-1],points[-1]['t']))
    def time_mean(ends, values):
        assert common[1] - common[0] >= 5
        weights = [max(0,min(end,common[1])-max(start,common[0])) for start,end in zip(ends,ends[1:])]
        return sum(v*w for v,w in zip(values,weights))/sum(weights)
    head,tail=points[0],points[-1]
    a,b=refs[0],refs[-1]
    app_net=[tail['lo0'][k]-head['lo0'][k] for k in ('received','sent')]
    sys_net=[v-u for v,u in zip(b['lo0'],a['lo0'])]
    app_disk=sum(tail[k]-head[k] for k in ('disk_read','disk_write'))
    ref_disk=b['disk_bytes']-a['disk_bytes']
    # Process percentages in both the UI and JSON use the whole Mac as denominator.
    single=100/int(run('/usr/sbin/sysctl','-n','hw.logicalcpu'))
    yes=[p['yes'] for p in points if p['yes'] is not None]
    app_busy=time_mean([p['t'] for p in points], [p['cpu'] for p in points[1:]])
    ref_busy=time_mean(top_times,top_busy)
    mem_error=max(abs(s['memory']['used']-r['vm']['used']) for s,r in zip(points,refs))
    absolute_net=max(abs(s['lo0'][k]-r['lo0'][i]) for s,r in zip(points,refs) for i,k in enumerate(('received','sent')))
    gpu_error=statistics.mean(abs(s['gpu']-r['gpu']) for s,r in zip(points,refs))
    result={'local_start':datetime.datetime.fromtimestamp(head['t']).astimezone().isoformat(timespec='seconds'),
        'load_window':[load_start,load_end],'transfer':movement,'metal':gpu_out,'single_core_full_machine_percent':single,
        'yes_median':statistics.median(yes) if yes else None,'top_busy':top_busy,'top_interval_endpoints':top_times,'cpu_common_window':common,'top_mean':ref_busy,'app_mean':app_busy,
        'max_vm_used_error_bytes':mem_error,'net_app_delta':app_net,'netstat_delta':sys_net,'max_absolute_net_counter_error':absolute_net,
        'disk_app_delta':app_disk,'iostat_delta':ref_disk,'mean_gpu_error_points':gpu_error,'samples':points,'system':refs}
    result['checks']={
        'top_mean_within_8pp':abs(ref_busy-app_busy)<8,
        'yes_in_top_5_near_one_core':len(yes)>=4 and 0.60*single < statistics.median(yes) < 1.15*single,
        'vm_stat_within_2pct_of_physical':mem_error<0.02*head['memory']['total'],
        'swap_within_1MiB':all(abs(s['memory']['swap']-r['swap'])<=1024**2 for s,r in zip(points,refs)),
        'loopback_payload_each_direction':all(n>=PAYLOAD for n in app_net),
        'netstat_absolute_and_delta_within_4MiB':absolute_net<4*1024**2 and max(abs(u-v) for u,v in zip(app_net,sys_net))<4*1024**2,
        'iostat_delta_within_5pct_or_8MiB': abs(app_disk-ref_disk)<max(abs(ref_disk)*.05,8*1024**2) and tail['disk_write']-head['disk_write']>=PAYLOAD,
        'df_capacity_and_free_within_16MiB':all(s['volume_total']==r['df_total'] and abs(s['volume_free']-r['df_free'])<16*1024**2 for s,r in zip(points,refs)),
        'pmset_agrees':all(s['percent']==r['battery_percent'] and s['ac']==r['ac'] for s,r in zip(points,refs)),
        'metal_and_gpu_active':max(p['gpu'] for p in points)>50 and gpu_error<20,
        'sensors_report_real_values':all(all(v is not None and 0<v<126 for v in s['temps']) and len(s['fans'])>0 for s in points)}
    output.parent.mkdir(parents=True,exist_ok=True)
    output.write_text(json.dumps(result,ensure_ascii=False,indent=2,allow_nan=False)+'\n')
    print(json.dumps({**result['checks'],'result':str(output)},ensure_ascii=False,indent=2))
    return all(result['checks'].values())

if __name__=='__main__':
    parser=argparse.ArgumentParser()
    parser.add_argument('--output',type=Path,default=ROOT/'.build/compare.json')
    sys.exit(0 if compare(parser.parse_args().output) else 1)
