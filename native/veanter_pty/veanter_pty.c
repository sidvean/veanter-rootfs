#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <signal.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

static void throw_io_exception(JNIEnv *env, const char *msg) {
    jclass cls = (*env)->FindClass(env, "java/io/IOException");
    if (cls != NULL) {
        (*env)->ThrowNew(env, cls, msg);
    }
}

static char **jstring_array_to_c(JNIEnv *env, jobjectArray arr, int extra_head) {
    jsize len = (arr != NULL) ? (*env)->GetArrayLength(env, arr) : 0;
    char **res = (char **)calloc((size_t)(len + extra_head + 1), sizeof(char *));
    if (res == NULL) {
        return NULL;
    }
    for (jsize i = 0; i < len; i++) {
        jstring s = (jstring)(*env)->GetObjectArrayElement(env, arr, i);
        if (s != NULL) {
            const char *utf = (*env)->GetStringUTFChars(env, s, NULL);
            if (utf != NULL) {
                res[i + extra_head] = strdup(utf);
                (*env)->ReleaseStringUTFChars(env, s, utf);
            }
            (*env)->DeleteLocalRef(env, s);
        }
    }
    return res;
}

static void free_c_array(char **arr) {
    if (arr == NULL) return;
    for (int i = 0; arr[i] != NULL; i++) {
        free(arr[i]);
    }
    free(arr);
}

static int open_pty_master(char *slave_path, size_t slave_path_len) {
    int ptm = open("/dev/ptmx", O_RDWR | O_CLOEXEC);
    if (ptm < 0) return -1;

    int unlock = 0;
    if (ioctl(ptm, TIOCSPTLCK, &unlock) != 0) {
        close(ptm);
        return -1;
    }

    if (ptsname_r(ptm, slave_path, slave_path_len) != 0) {
        close(ptm);
        return -1;
    }

    return ptm;
}

static void sleep_ms(long ms) {
    struct timespec ts;
    ts.tv_sec = ms / 1000;
    ts.tv_nsec = (ms % 1000) * 1000000L;
    nanosleep(&ts, NULL);
}

static int pid_alive(pid_t pid) {
    if (pid <= 0) return 0;
    int status = 0;
    pid_t r = waitpid(pid, &status, WNOHANG);
    if (r == pid) return 0;
    if (r < 0 && errno == ECHILD) {
        return (kill(pid, 0) == 0 || errno == EPERM) ? 1 : 0;
    }
    return 1;
}

JNIEXPORT jint JNICALL
Java_com_sidvean_codevean_veanter_nativebridge_VeanterPtyBridge_createSubprocess(
    JNIEnv *env,
    jclass clazz,
    jstring jcmd,
    jobjectArray jargs,
    jobjectArray jenv,
    jstring jcwd,
    jint rows,
    jint cols,
    jintArray joutPid
) {
    (void)clazz;
    if (jcmd == NULL) {
        throw_io_exception(env, "Command path must not be null");
        return -1;
    }

    const char *cmd = (*env)->GetStringUTFChars(env, jcmd, NULL);
    if (cmd == NULL) return -1;
    char *cmd_dup = strdup(cmd);
    (*env)->ReleaseStringUTFChars(env, jcmd, cmd);

    char *cwd_dup = NULL;
    if (jcwd != NULL) {
        const char *cwd = (*env)->GetStringUTFChars(env, jcwd, NULL);
        if (cwd != NULL) {
            cwd_dup = strdup(cwd);
            (*env)->ReleaseStringUTFChars(env, jcwd, cwd);
        }
    }

    char **argv = jstring_array_to_c(env, jargs, 1);
    if (argv == NULL) {
        free(cmd_dup);
        free(cwd_dup);
        throw_io_exception(env, "Out of memory allocating argv");
        return -1;
    }
    argv[0] = strdup(cmd_dup);

    char **envp = (jenv != NULL) ? jstring_array_to_c(env, jenv, 0) : NULL;

    char slave_name[128] = {0};
    int ptm = open_pty_master(slave_name, sizeof(slave_name));
    if (ptm < 0) {
        int err = errno;
        free(cmd_dup);
        free(cwd_dup);
        free_c_array(argv);
        free_c_array(envp);
        throw_io_exception(env, strerror(err));
        return -1;
    }

    struct winsize ws;
    memset(&ws, 0, sizeof(ws));
    ws.ws_row = (unsigned short)(rows > 0 ? rows : 24);
    ws.ws_col = (unsigned short)(cols > 0 ? cols : 80);
    ioctl(ptm, TIOCSWINSZ, &ws);

    pid_t pid = fork();
    if (pid < 0) {
        int err = errno;
        close(ptm);
        free(cmd_dup);
        free(cwd_dup);
        free_c_array(argv);
        free_c_array(envp);
        throw_io_exception(env, strerror(err));
        return -1;
    }

    if (pid == 0) {
        // Child process: detach from parent session and attach slave PTY.
        close(ptm);
        setsid();

        int pts = open(slave_name, O_RDWR);
        if (pts < 0) _exit(126);
        ioctl(pts, TIOCSCTTY, 0);

        dup2(pts, STDIN_FILENO);
        dup2(pts, STDOUT_FILENO);
        dup2(pts, STDERR_FILENO);
        if (pts > STDERR_FILENO) close(pts);

        if (cwd_dup != NULL && chdir(cwd_dup) != 0) {
            _exit(126);
        }

        if (envp != NULL) {
            execve(cmd_dup, argv, envp);
        } else {
            execv(cmd_dup, argv);
        }
        _exit(127);
    }

    free(cmd_dup);
    free(cwd_dup);
    free_c_array(argv);
    free_c_array(envp);

    if (joutPid != NULL && (*env)->GetArrayLength(env, joutPid) > 0) {
        jint pid_val = (jint)pid;
        (*env)->SetIntArrayRegion(env, joutPid, 0, 1, &pid_val);
    }

    return (jint)ptm;
}

JNIEXPORT void JNICALL
Java_com_sidvean_codevean_veanter_nativebridge_VeanterPtyBridge_setPtyWindowSize(
    JNIEnv *env,
    jclass clazz,
    jint masterFd,
    jint rows,
    jint cols
) {
    (void)env;
    (void)clazz;
    if (masterFd < 0) return;

    struct winsize ws;
    memset(&ws, 0, sizeof(ws));
    ws.ws_row = (unsigned short)(rows > 0 ? rows : 24);
    ws.ws_col = (unsigned short)(cols > 0 ? cols : 80);
    ioctl(masterFd, TIOCSWINSZ, &ws);
}

JNIEXPORT jint JNICALL
Java_com_sidvean_codevean_veanter_nativebridge_VeanterPtyBridge_waitFor(
    JNIEnv *env,
    jclass clazz,
    jint pid
) {
    (void)env;
    (void)clazz;
    if (pid <= 0) return -1;

    int status = 0;
    pid_t r;
    do {
        r = waitpid((pid_t)pid, &status, 0);
    } while (r < 0 && errno == EINTR);

    if (r < 0) return -1;
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
    return status;
}

JNIEXPORT void JNICALL
Java_com_sidvean_codevean_veanter_nativebridge_VeanterPtyBridge_terminateGracefully(
    JNIEnv *env,
    jclass clazz,
    jint prootPid,
    jint guestChildPid
) {
    (void)env;
    (void)clazz;

    // Step 1: Ask guest child process group to exit cleanly.
    if (guestChildPid > 0) {
        kill(-guestChildPid, SIGTERM);
        kill(guestChildPid, SIGTERM);
    }

    // Step 2: Poll up to 5 seconds (50 x 100ms).
    for (int i = 0; i < 50; i++) {
        int guest_up = (guestChildPid > 0) ? pid_alive((pid_t)guestChildPid) : 0;
        int proot_up = (prootPid > 0) ? pid_alive((pid_t)prootPid) : 0;
        if (!guest_up && !proot_up) return;
        sleep_ms(100);
    }

    // Step 3: proot ignores SIGTERM; send SIGQUIT to unwind cleanly.
    if (prootPid > 0 && pid_alive((pid_t)prootPid)) {
        kill((pid_t)prootPid, SIGQUIT);
        for (int i = 0; i < 15; i++) {
            if (!pid_alive((pid_t)prootPid)) break;
            sleep_ms(100);
        }
    }

    // Step 4: Hard SIGKILL fallback if still alive.
    if (guestChildPid > 0 && pid_alive((pid_t)guestChildPid)) {
        kill(-guestChildPid, SIGKILL);
        kill(guestChildPid, SIGKILL);
    }
    if (prootPid > 0 && pid_alive((pid_t)prootPid)) {
        kill((pid_t)prootPid, SIGKILL);
    }
}

JNIEXPORT void JNICALL
Java_com_sidvean_codevean_veanter_nativebridge_VeanterPtyBridge_closeFd(
    JNIEnv *env,
    jclass clazz,
    jint fd
) {
    (void)env;
    (void)clazz;
    if (fd >= 0) {
        close(fd);
    }
}
