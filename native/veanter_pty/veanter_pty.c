#define _GNU_SOURCE

#include <errno.h>
#include <fcntl.h>
#include <jni.h>
#include <limits.h>
#include <signal.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <termios.h>
#include <unistd.h>

extern char **environ;

static char *copy_java_string(JNIEnv *env, jstring value) {
    if (value == NULL) {
        return NULL;
    }

    const char *utf = (*env)->GetStringUTFChars(env, value, NULL);
    if (utf == NULL) {
        return NULL;
    }

    char *copy = strdup(utf);
    (*env)->ReleaseStringUTFChars(env, value, utf);
    return copy;
}

static char **copy_java_string_array(JNIEnv *env, jobjectArray values,
                                     jsize *count) {
    *count = values == NULL ? 0 : (*env)->GetArrayLength(env, values);
    char **copies = calloc((size_t)*count + 1, sizeof(*copies));
    if (copies == NULL) {
        return NULL;
    }

    for (jsize i = 0; i < *count; ++i) {
        jstring value = (jstring)(*env)->GetObjectArrayElement(env, values, i);
        copies[i] = copy_java_string(env, value);
        if (value != NULL) {
            (*env)->DeleteLocalRef(env, value);
        }
        if (copies[i] == NULL) {
            for (jsize j = 0; j < i; ++j) {
                free(copies[j]);
            }
            free(copies);
            return NULL;
        }
    }

    return copies;
}

static void free_string_array(char **values, jsize count) {
    if (values == NULL) {
        return;
    }
    for (jsize i = 0; i < count; ++i) {
        free(values[i]);
    }
    free(values);
}

static int write_child_error(int fd) {
    int child_errno = errno;
    const char *bytes = (const char *)&child_errno;
    size_t remaining = sizeof(child_errno);
    while (remaining > 0) {
        ssize_t written = write(fd, bytes, remaining);
        if (written < 0 && errno == EINTR) {
            continue;
        }
        if (written <= 0) {
            break;
        }
        bytes += written;
        remaining -= (size_t)written;
    }
    return child_errno;
}

JNIEXPORT jint JNICALL
Java_com_sidvean_codevean_veanter_nativebridge_VeanterPtyBridge_createSubprocess(
    JNIEnv *env, jobject bridge, jstring command, jobjectArray arguments,
    jobjectArray environment, jstring working_directory, jint rows, jint cols,
    jintArray out_pid) {
    (void)bridge;

    if (command == NULL || rows <= 0 || cols <= 0 ||
        rows > USHRT_MAX || cols > USHRT_MAX ||
        (out_pid != NULL && (*env)->GetArrayLength(env, out_pid) < 1)) {
        return -1;
    }

    char *cmd = copy_java_string(env, command);
    char *cwd = copy_java_string(env, working_directory);
    jsize argument_count = 0;
    jsize environment_count = 0;
    char **argument_values =
        copy_java_string_array(env, arguments, &argument_count);
    char **environment_values =
        environment == NULL
            ? NULL
            : copy_java_string_array(env, environment, &environment_count);
    char **argv = calloc((size_t)argument_count + 2, sizeof(*argv));
    if (cmd == NULL || argv == NULL ||
        (working_directory != NULL && cwd == NULL) ||
        argument_values == NULL ||
        (environment != NULL && environment_values == NULL)) {
        free(cmd);
        free(cwd);
        free(argv);
        free_string_array(argument_values, argument_count);
        free_string_array(environment_values, environment_count);
        return -1;
    }

    argv[0] = cmd;
    for (jsize i = 0; i < argument_count; ++i) {
        argv[i + 1] = argument_values[i];
    }

    int master_fd = open("/dev/ptmx", O_RDWR | O_NOCTTY | O_CLOEXEC);
    if (master_fd < 0) {
        goto cleanup;
    }

    int unlock = 0;
    if (ioctl(master_fd, TIOCSPTLCK, &unlock) < 0) {
        close(master_fd);
        master_fd = -1;
        goto cleanup;
    }

    char slave_name[PATH_MAX];
    if (ptsname_r(master_fd, slave_name, sizeof(slave_name)) != 0) {
        close(master_fd);
        master_fd = -1;
        goto cleanup;
    }

    struct winsize window = {
        .ws_row = (unsigned short)rows,
        .ws_col = (unsigned short)cols,
    };
    if (ioctl(master_fd, TIOCSWINSZ, &window) < 0) {
        close(master_fd);
        master_fd = -1;
        goto cleanup;
    }

    int error_pipe[2];
    if (pipe2(error_pipe, O_CLOEXEC) < 0) {
        close(master_fd);
        master_fd = -1;
        goto cleanup;
    }

    pid_t pid = fork();
    if (pid < 0) {
        close(error_pipe[0]);
        close(error_pipe[1]);
        close(master_fd);
        master_fd = -1;
        goto cleanup;
    }

    if (pid == 0) {
        close(error_pipe[0]);
        close(master_fd);
        if (setsid() < 0) {
            _exit(write_child_error(error_pipe[1]));
        }

        int slave_fd = open(slave_name, O_RDWR);
        if (slave_fd < 0) {
            _exit(write_child_error(error_pipe[1]));
        }
        if (ioctl(slave_fd, TIOCSCTTY, 0) < 0 ||
            ioctl(slave_fd, TIOCSWINSZ, &window) < 0) {
            _exit(write_child_error(error_pipe[1]));
        }
        for (int fd = STDIN_FILENO; fd <= STDERR_FILENO; ++fd) {
            if (dup2(slave_fd, fd) < 0) {
                _exit(write_child_error(error_pipe[1]));
            }
        }
        if (slave_fd > STDERR_FILENO) {
            close(slave_fd);
        }
        if (cwd != NULL && chdir(cwd) < 0) {
            _exit(write_child_error(error_pipe[1]));
        }
        execve(cmd, argv, environment_values == NULL ? environ
                                                    : environment_values);
        _exit(write_child_error(error_pipe[1]));
    }

    close(error_pipe[1]);
    int child_errno = 0;
    size_t received = 0;
    while (received < sizeof(child_errno)) {
        ssize_t count = read(error_pipe[0], (char *)&child_errno + received,
                             sizeof(child_errno) - received);
        if (count < 0 && errno == EINTR) {
            continue;
        }
        if (count <= 0) {
            break;
        }
        received += (size_t)count;
    }
    close(error_pipe[0]);
    if (received != 0) {
        int status;
        while (waitpid(pid, &status, 0) < 0 && errno == EINTR) {
        }
        close(master_fd);
        master_fd = -1;
        errno = child_errno;
        goto cleanup;
    }

    if (out_pid != NULL) {
        jint java_pid = (jint)pid;
        (*env)->SetIntArrayRegion(env, out_pid, 0, 1, &java_pid);
    }

cleanup:
    free(cmd);
    free(cwd);
    free(argv);
    free_string_array(argument_values, argument_count);
    free_string_array(environment_values, environment_count);
    return master_fd;
}

JNIEXPORT void JNICALL
Java_com_sidvean_codevean_veanter_nativebridge_VeanterPtyBridge_setPtyWindowSize(
    JNIEnv *env, jobject bridge, jint master_fd, jint rows, jint cols) {
    (void)env;
    (void)bridge;
    if (rows <= 0 || cols <= 0 || rows > USHRT_MAX || cols > USHRT_MAX) {
        return;
    }
    struct winsize window = {
        .ws_row = (unsigned short)rows,
        .ws_col = (unsigned short)cols,
    };
    (void)ioctl(master_fd, TIOCSWINSZ, &window);
}

JNIEXPORT jint JNICALL
Java_com_sidvean_codevean_veanter_nativebridge_VeanterPtyBridge_waitFor(
    JNIEnv *env, jobject bridge, jint pid) {
    (void)env;
    (void)bridge;
    if (pid <= 0) {
        return -1;
    }

    int status;
    pid_t result;
    do {
        result = waitpid((pid_t)pid, &status, 0);
    } while (result < 0 && errno == EINTR);
    if (result < 0) {
        return -1;
    }
    if (WIFEXITED(status)) {
        return WEXITSTATUS(status);
    }
    if (WIFSIGNALED(status)) {
        return 128 + WTERMSIG(status);
    }
    return -1;
}

static int process_is_alive(pid_t pid) {
    if (kill(pid, 0) == 0 || errno == EPERM) {
        return 1;
    }
    return errno != ESRCH;
}

static int wait_for_process(pid_t pid, unsigned int timeout_ms) {
    const unsigned int interval_ms = 50;
    for (unsigned int elapsed = 0; elapsed < timeout_ms;
         elapsed += interval_ms) {
        if (!process_is_alive(pid)) {
            return 0;
        }
        usleep(interval_ms * 1000);
    }
    return !process_is_alive(pid);
}

JNIEXPORT void JNICALL
Java_com_sidvean_codevean_veanter_nativebridge_VeanterPtyBridge_terminateGracefully(
    JNIEnv *env, jobject bridge, jint proot_pid, jint guest_child_pid) {
    (void)env;
    (void)bridge;
    if (guest_child_pid > 0) {
        (void)kill(-(pid_t)guest_child_pid, SIGTERM);
        (void)wait_for_process(-(pid_t)guest_child_pid, 5000);
    }
    if (proot_pid > 0 && process_is_alive((pid_t)proot_pid)) {
        (void)kill((pid_t)proot_pid, SIGQUIT);
        if (!wait_for_process((pid_t)proot_pid, 1000)) {
            (void)kill((pid_t)proot_pid, SIGKILL);
        }
    }
    if (guest_child_pid > 0 &&
        process_is_alive(-(pid_t)guest_child_pid)) {
        (void)kill(-(pid_t)guest_child_pid, SIGKILL);
    }
}

JNIEXPORT void JNICALL
Java_com_sidvean_codevean_veanter_nativebridge_VeanterPtyBridge_closeFd(
    JNIEnv *env, jobject bridge, jint fd) {
    (void)env;
    (void)bridge;
    if (fd >= 0) {
        (void)close(fd);
    }
}
