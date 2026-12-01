// Isolated test executable; never connects outside the supplied /tmp fixture.
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/time.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>

int main(int argc, const char **argv) {
    if (argc != 2 || strncmp(argv[1], "/tmp/cfproxy-", 13) != 0) return 2;
    struct sockaddr_un address = {0};
    address.sun_family = AF_UNIX; address.sun_len = sizeof(address);
    if (strlcpy(address.sun_path, argv[1], sizeof(address.sun_path)) >= sizeof(address.sun_path)) return 2;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return 3;
    int no_signal = 1; struct timeval timeout = {3, 0};
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &no_signal, sizeof(no_signal));
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    if (connect(fd, (const struct sockaddr *)&address, sizeof(address)) != 0) { close(fd); return 4; }
    usleep(250000); // A real CoFish client validates the helper before sending.
    const char request[] = "{\"version\":1,\"id\":\"7b10fdf9-bfe9-4cc5-8aca-4fd169467fdc\",\"command\":\"status\"}\n";
    if (send(fd, request, sizeof(request)-1, 0) != sizeof(request)-1) { close(fd); return 5; }
    char response[8192]; size_t length = 0;
    while (length < sizeof(response)) {
        ssize_t n = recv(fd, response + length, sizeof(response) - length, 0);
        if (n <= 0) break;
        length += n;
        if (memchr(response, '\n', length)) break;
    }
    close(fd);
    if (length == 0) return 6;
    return fwrite(response, 1, length, stdout) == length ? 0 : 7;
}
