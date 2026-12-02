#include "Counters.h"
#include <libproc.h>
#include <net/if.h>
#include <net/if_mib.h>
#include <stdlib.h>
#include <sys/socket.h>
#include <sys/sysctl.h>

void enumerate_interfaces(NetReceiver receive, void *context) {
    struct if_nameindex *all = if_nameindex();
    if (!all) return;
    for (struct if_nameindex *ifp = all; ifp->if_index; ifp++) {
        int mib[] = {CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA,
                     (int)ifp->if_index, IFDATA_GENERAL};
        struct ifmibdata row;
        size_t len = sizeof row;
        if (!sysctl(mib, 6, &row, &len, NULL, 0) && len == sizeof row)
            receive(ifp->if_name, row.ifmd_data.ifi_ibytes, row.ifmd_data.ifi_obytes, context);
    }
    if_freenameindex(all);
}

void enumerate_processes(ProcessReceiver receive, void *context) {
    int count = proc_listallpids(NULL, 0);
    if (count <= 0) return;
    int bytes = (count + 128) * sizeof(pid_t);
    pid_t *pids = malloc(bytes);
    if (!pids) return;
    count = proc_listallpids(pids, bytes);
    for (int i = 0; i < count && i < bytes / (int)sizeof(pid_t); i++) {
        struct proc_taskallinfo p = {0};
        if (proc_pidinfo(pids[i], PROC_PIDTASKALLINFO, 0, &p, sizeof p) != sizeof p) continue;
        const char *name = p.pbsd.pbi_name[0] ? p.pbsd.pbi_name : p.pbsd.pbi_comm;
        struct rusage_info_v2 usage = {0};
        int got_usage = proc_pid_rusage(pids[i], RUSAGE_INFO_V2, (rusage_info_t *)&usage) == 0;
        receive(pids[i], p.pbsd.pbi_start_tvsec * 1000000 + p.pbsd.pbi_start_tvusec, name,
                p.ptinfo.pti_total_user + p.ptinfo.pti_total_system, p.ptinfo.pti_resident_size,
                got_usage ? usage.ri_phys_footprint : UINT64_MAX,
                got_usage ? usage.ri_diskio_bytesread : UINT64_MAX,
                got_usage ? usage.ri_diskio_byteswritten : UINT64_MAX, context);
    }
    free(pids);
}
