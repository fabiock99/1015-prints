#ifndef SELPHY_PRINT_QUEUE_H
#define SELPHY_PRINT_QUEUE_H

/* Adapted from selphyC1500print, MIT, (c) 2026 Michele Spinolo, see LICENSES/. */

/* The only door to the print system (CUPS): the state of the SELPHY's queue and of our jobs there, one JPEG
   sent as it is, one of our jobs cancelled. No queue is ever changed. Swift opens it in PrintSystem.swift only. */

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    /* 1 when a queue with this name (or this display name) exists. */
    int found;
    /* IPP printer-state: 3 idle, 4 processing, 5 stopped; 0 unknown. */
    int state;
    /* printer-is-accepting-jobs: 1 yes, 0 no, -1 unknown. */
    int accepting;
    char queue[256];
    char reasons[1024];
    char make_and_model[256];
    /* Where the queue sends its jobs (device-uri): an address, or the printer's Bonjour name. */
    char device_uri[1024];
} selphy_queue_info;

typedef struct {
    int id;
    /* IPP job-state: 3 pending, 4 held, 5 processing, 6 stopped, 7 canceled, 8 aborted, 9 completed. */
    int state;
    long creation_time;
    long completed_time;
    char title[256];
} selphy_job_info;

/* Fills `out` for the queue of the first SELPHY CP1500 set up on this Mac, never for another printer. Returns 1 when
   the print system answered (found tells whether there is one), -1 when it could not be asked. */
int selphy_find_queue(selphy_queue_info *out);

/* Whether `queue` knows the borderless Postcard: 1 yes, 0 no, -1 unknown. */
int selphy_queue_borderless(const char *queue);

/* The current user's jobs on `queue` (queue name), all states; at most `max`. Returns the number
   written, or -1 when the print system could not be asked. */
int selphy_queue_jobs(const char *queue, selphy_job_info *out, int max);
/* The same, only the jobs not finished yet (pending, held, processing, stopped): a short list,
   for following a sheet while it prints. */
int selphy_queue_active_jobs(const char *queue, selphy_job_info *out, int max);

/* Sends one finished sheet to `queue` as borderless Postcard: the queue of an AirPrint printer hands the JPEG on byte
   for byte. Returns the job's id, or -1 with the reason in `problem`. THIS PRINTS. */
int selphy_send_sheet(const char *queue, const void *data, size_t length, const char *title, char *problem, size_t problem_size);

/* Cancels one of our own jobs. Returns 1 when the print system took it. */
int selphy_cancel_job(const char *queue, int job);

/* Looks up on the local network the computer or printer behind a Bonjour service (`name` as people
   read it, `type` such as "_ipp._tcp"), waiting at most `timeout_ms`. Returns 1 with its host name in
   `host` and its port in `port` (unless NULL), 0 when nobody answered in time, -1 when the lookup failed. */
int selphy_resolve_service(const char *name, const char *type, const char *domain, int timeout_ms,
                           char *host, size_t host_size, int *port);

/* Asks the printer itself, over IPP, how the job named `title` ended. The queue's own word is not enough: it calls
   "completed" also a job cancelled on the printer, or lost when it was switched off. Returns 1 with `state` (7 cancelled,
   8 aborted, 9 completed) and `ago`, the seconds since then (-1: not said); 0 when it lists no such job; -1 when it
   does not answer. Prints and changes nothing. */
int selphy_printer_finished_job(const char *host, int port, int encrypted, const char *resource, const char *title,
                                int timeout_ms, int *state, int *ago);

#ifdef __cplusplus
}
#endif

#endif
