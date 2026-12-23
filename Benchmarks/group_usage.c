// External measurement only, never linked into the app or preview extension.
#include <libproc.h>
#include <mach/mach_time.h>
#include <sys/resource.h>

int read_usage(int pid, double *values) {
    struct rusage_info_v4 row = {0};
    if (pid <= 0 || proc_pid_rusage(pid, RUSAGE_INFO_V4, (rusage_info_t *)&row)) return 0;
    mach_timebase_info_data_t rate;
    mach_timebase_info(&rate);
    double seconds = ((double) rate.numer / rate.denom) / 1e9;
    values[0] = row.ri_phys_footprint / 1048576.;
    values[1] = row.ri_lifetime_max_phys_footprint / 1048576.;
    values[2] = (row.ri_user_time + row.ri_system_time) * seconds;
    values[3] = (row.ri_child_user_time + row.ri_child_system_time) * seconds;
    values[4] = (double) row.ri_proc_start_abstime;
    return 1;
}
