/* Clickteam format reference: Bioruebe's cicdec (BSD 3-Clause, see LICENSE.cicdec). */
#define _POSIX_C_SOURCE 200809L
#define _FILE_OFFSET_BITS 64

#include <bzlib.h>
#include <errno.h>
#include <fcntl.h>
#include <inttypes.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <sys/stat.h>
#include <unistd.h>
#include <zlib.h>

enum {
    FILE_LIST = 0x143a,
    FILE_DATA = 0x7f7f,
    ZLIB_METHOD = 1,
    BZIP2_METHOD = 2,
    MAX_TABLE_SIZE = 1024 * 1024,
    CHUNK_SIZE = 32 * 1024,
    FILE_PATH_OFFSET = 68
};

struct archive {
    FILE *exe;
    FILE *d01;
    uint64_t data_start;
    uint32_t data_size;
    uint32_t first_size;
};

struct target {
    const char *name;
    const char *part;
    uint32_t offset;
    uint32_t stored;
    uint32_t size;
    bool staged;
};

static uint16_t le16(const unsigned char *bytes)
{
    return (uint16_t)(bytes[0] | (bytes[1] << 8));
}

static uint32_t le32(const unsigned char *bytes)
{
    return le16(bytes) | ((uint32_t)le16(bytes + 2) << 16);
}

static bool read_at(FILE *file, uint64_t offset, void *buffer, size_t size)
{
    return fseeko(file, (off_t)offset, SEEK_SET) == 0 &&
           fread(buffer, 1, size, file) == size;
}

static off_t file_size(FILE *file)
{
    return fseeko(file, 0, SEEK_END) == 0 ? ftello(file) : -1;
}

static bool find_overlay(FILE *file, uint64_t length, uint64_t *start)
{
    static const unsigned char signature[] = {0x77, 0x77, 0x67, 0x54, 0x29, 0x48};
    unsigned char dos[64], pe[24], section[40], optional[64], magic[sizeof signature];
    if (!read_at(file, 0, dos, sizeof dos) || memcmp(dos, "MZ", 2) != 0)
        return false;

    uint64_t pe_start = le32(dos + 0x3c);
    if (!read_at(file, pe_start, pe, sizeof pe) || memcmp(pe, "PE\0\0", 4) != 0)
        return false;

    uint64_t optional_start = pe_start + sizeof pe;
    uint16_t optional_size = le16(pe + 20);
    uint16_t section_count = le16(pe + 6);
    uint64_t section_start = optional_start + optional_size;
    uint64_t section_end = section_start + section_count * sizeof section;
    if (optional_size < sizeof optional || section_count == 0 || section_end > length ||
        !read_at(file, optional_start, optional, sizeof optional) || le16(optional) != 0x10b)
        return false;

    uint64_t end = le32(optional + 60);  /* PE SizeOfHeaders */
    if (end < section_end)
        return false;
    for (uint16_t i = 0; i < section_count; ++i) {
        if (!read_at(file, section_start + i * sizeof section, section, sizeof section))
            return false;
        uint32_t raw_size = le32(section + 16);
        uint64_t raw_end = (uint64_t)le32(section + 20) + raw_size;
        if (raw_size && raw_end > end)
            end = raw_end;
    }

    *start = end + sizeof signature;
    return *start <= length && read_at(file, end, magic, sizeof magic) &&
           memcmp(magic, signature, sizeof magic) == 0;
}

static const char *find_blocks(struct archive *archive, uint64_t length,
                               uint64_t *table_start, uint32_t *table_size)
{
    uint64_t pos;
    if (!find_overlay(archive->exe, length, &pos))
        return "Clickteam overlay signature not found after the PE sections";

    while (length - pos >= 8) {
        unsigned char header[8];
        if (!read_at(archive->exe, pos, header, sizeof header))
            return "cannot read Clickteam block header";
        pos += sizeof header;
        uint16_t type = le16(header);
        uint32_t size = le32(header + 4);

        if (type == FILE_DATA) {
            /* The block size counts payload bytes across both volumes. Each
               volume's four-byte length word is outside that payload. */
            unsigned char word[4];
            uint64_t start = pos + sizeof word;
            if (start > length || !read_at(archive->exe, pos, word, sizeof word))
                return "missing first data volume length";
            archive->data_start = start;
            archive->data_size = size;
            archive->first_size = le32(word);
            if (archive->first_size != length - start || archive->first_size > size)
                return "invalid first data volume length";
            return *table_size ? NULL : "Clickteam file table block is missing";
        }

        if (size > length - pos)
            return "truncated Clickteam metadata block";
        if (type == FILE_LIST) {
            if (*table_size || size <= 5 || size > MAX_TABLE_SIZE)
                return "invalid Clickteam file table block size";
            *table_start = pos;
            *table_size = size;
        }
        pos += size;
    }
    return "Clickteam file data block is missing";
}

static const char *load_table(FILE *file, uint64_t offset, uint32_t size,
                              unsigned char **table, uint32_t *table_size)
{
    unsigned char header[5];
    if (!read_at(file, offset, header, sizeof header))
        return "cannot read file table header";
    *table_size = le32(header);
    if (header[4] != ZLIB_METHOD)
        return "unsupported file table compression (expected zlib)";
    if (*table_size < 4 || *table_size > MAX_TABLE_SIZE)
        return "invalid uncompressed file table size";

    unsigned char *input = malloc(size - sizeof header);
    *table = malloc(*table_size);
    const char *error = "out of memory reading file table";
    if (input && *table) {
        if (fread(input, 1, size - sizeof header, file) != size - sizeof header) {
            error = "cannot read compressed file table";
        } else {
            z_stream stream = {0};
            stream.next_in = input;
            stream.avail_in = size - sizeof header;
            stream.next_out = *table;
            stream.avail_out = *table_size;
            error = "invalid zlib file table stream";
            if (inflateInit(&stream) == Z_OK) {
                if (inflate(&stream, Z_FINISH) == Z_STREAM_END &&
                    stream.avail_in == 0 && stream.total_out == *table_size)
                    error = NULL;
                inflateEnd(&stream);
            }
        }
    }
    free(input);
    return error;
}

static const char *parse_table(const unsigned char *table, uint32_t length,
                               uint32_t data_size, bool list,
                               struct target *targets, size_t target_count)
{
    uint16_t count = le16(table);
    const unsigned char *row = table + 4;
    const unsigned char *end = table + length;
    if (list)
        puts("bytes\tstored\toffset\tpath");

    /* Build 30 file table layout. Nonzero types describe installer actions. */
    for (uint16_t i = 0; i < count; ++i) {
        if (end - row < 4)
            return "truncated file table entry";
        uint16_t row_size = le16(row);
        if (row_size < 4 || row_size > end - row)
            return "invalid file table entry length";
        const unsigned char *entry = row;
        row += row_size;
        if (le16(entry + 2) != 0)
            continue;
        if (row_size <= FILE_PATH_OFFSET)
            return "file table entry is too short";

        uint32_t offset = le32(entry + 6);
        uint32_t stored = le32(entry + 10);
        uint32_t size = le32(entry + 18);
        const unsigned char *path = entry + FILE_PATH_OFFSET;
        const unsigned char *nul = memchr(path, 0, row - path);
        if (!nul || nul == path)
            return "invalid path in file table";
        for (const unsigned char *p = path; p != nul; ++p) {
            if (*p < 0x20 || *p == 0x7f)
                return "invalid path in file table";
        }
        if ((uint64_t)offset + stored > data_size || (size && !stored))
            return "file table entry extends beyond the data block";

        const char *name = (const char *)path;
        if (list) {
            printf("%" PRIu32 "\t%" PRIu32 "\t%" PRIu32 "\t%s\n", size, stored, offset, name);
            continue;
        }
        if (strncasecmp(name, "peril\\", 6) != 0)
            continue;
        for (size_t j = 0; j < target_count; ++j) {
            if (strcasecmp(name + 6, targets[j].name) != 0)
                continue;
            if (targets[j].stored || stored <= 1 || !size)
                return "duplicate or empty PPTP file table entry";
            targets[j].offset = offset;
            targets[j].stored = stored;
            targets[j].size = size;
        }
    }
    return row == end ? NULL : "unexpected bytes after file table entries";
}

static const char *open_second_volume(struct archive *archive, const char *installer)
{
    const char *base = strrchr(installer, '/');
    base = base ? base + 1 : installer;
    const char *ext = strrchr(base, '.');
    size_t stem = ext ? (size_t)(ext - installer) : strlen(installer);
    char *path = malloc(stem + sizeof ".D01");
    if (!path)
        return "out of memory locating the .D01 volume";

    memcpy(path, installer, stem);
    memcpy(path + stem, ".D01", sizeof ".D01");
    archive->d01 = fopen(path, "rb");
    if (!archive->d01 && errno == ENOENT) {
        path[stem + 1] = 'd';
        archive->d01 = fopen(path, "rb");
    }
    int open_error = errno;
    free(path);
    if (!archive->d01) {
        return open_error == ENOENT ? "missing .D01 or .d01 volume beside the installer" :
                                      "cannot open the .D01 or .d01 volume";
    }

    unsigned char word[4];
    uint32_t expected = archive->data_size - archive->first_size;
    if (!read_at(archive->d01, 0, word, sizeof word) || le32(word) != expected ||
        file_size(archive->d01) != (off_t)expected + (off_t)sizeof word)
        return "invalid or truncated .D01 volume (length does not match installer)";
    return NULL;
}

static bool read_payload(const struct archive *archive, uint64_t offset,
                         unsigned char *buffer, size_t size)
{
    if (offset < archive->first_size) {
        uint64_t available = archive->first_size - offset;
        size_t first = available < size ? (size_t)available : size;
        if (!read_at(archive->exe, archive->data_start + offset, buffer, first))
            return false;
        offset += first;
        buffer += first;
        size -= first;
    }
    return size == 0 || (archive->d01 &&
           read_at(archive->d01, 4 + offset - archive->first_size, buffer, size));
}

static const char *extract_bzip2(const struct archive *archive, const struct target *target,
                                 FILE *output)
{
    unsigned char method;
    if (!read_payload(archive, target->offset, &method, 1))
        return "cannot read compression method";
    if (method != BZIP2_METHOD)
        return "unsupported file compression (expected bzip2)";

    uint64_t offset = (uint64_t)target->offset + 1;
    uint32_t input_left = target->stored - 1;
    uint32_t output_left = target->size;
    char input[CHUNK_SIZE], buffer[CHUNK_SIZE];
    bz_stream stream = {0};
    if (BZ2_bzDecompressInit(&stream, 0, 0) != BZ_OK)
        return "cannot initialize bzip2 decompression";

    const char *error = NULL;
    for (;;) {
        if (!stream.avail_in && input_left) {
            unsigned int size = input_left < sizeof input ? input_left : sizeof input;
            if (!read_payload(archive, offset, (unsigned char *)input, size)) {
                error = "cannot read compressed data";
                break;
            }
            offset += size;
            input_left -= size;
            stream.next_in = input;
            stream.avail_in = size;
        }
        unsigned int before = stream.avail_in;
        stream.next_out = buffer;
        stream.avail_out = sizeof buffer;
        int status = BZ2_bzDecompress(&stream);
        size_t produced = sizeof buffer - stream.avail_out;
        if (status != BZ_OK && status != BZ_STREAM_END) {
            error = "corrupt bzip2 stream";
            break;
        }
        if (produced > output_left) {
            error = "bzip2 output exceeds the file table size";
            break;
        }
        if (fwrite(buffer, 1, produced, output) != produced) {
            error = "cannot write partial output file";
            break;
        }
        output_left -= (uint32_t)produced;
        if (status == BZ_STREAM_END) {
            if (input_left || stream.avail_in || output_left)
                error = "bzip2 stream length does not match the file table";
            break;
        }
        if (!produced && stream.avail_in == before) {
            error = "truncated bzip2 stream";
            break;
        }
    }
    BZ2_bzDecompressEnd(&stream);
    return error;
}

static const char *stage_file(int directory, const struct archive *archive,
                              struct target *target)
{
    int fd = openat(directory, target->part, O_WRONLY | O_CREAT | O_EXCL, 0666);
    if (fd < 0)
        return strerror(errno);
    target->staged = true;
    FILE *file = fdopen(fd, "wb");
    if (!file) {
        close(fd);
        return "cannot open partial output stream";
    }
    const char *error = extract_bzip2(archive, target, file);
    if (!error) {
        if (fflush(file) != 0)
            error = "cannot flush partial output file";
        else if (fsync(fd) != 0)
            error = "cannot sync partial output file";
    }
    if (fclose(file) != 0 && !error)
        error = "cannot close partial output file";
    return error;
}

static bool sync_directory(int directory)
{
    /* Some filesystems do not support fsync on directories. */
    return fsync(directory) == 0 || errno == EINVAL || errno == ENOTSUP;
}

static int fail(const char *context, const char *message)
{
    if (context)
        fprintf(stderr, "pp-extract: %s: %s\n", context, message);
    else
        fprintf(stderr, "pp-extract: %s\n", message);
    return EXIT_FAILURE;
}

static int extract_files(struct archive *archive, const char *installer, const char *outdir,
                         struct target *targets, size_t count)
{
    for (size_t i = 0; i < count; ++i) {
        if (!targets[i].stored)
            return fail(targets[i].name, "file is missing from the peril folder in the installer");
    }
    if (archive->first_size < archive->data_size) {
        const char *error = open_second_volume(archive, installer);
        if (error)
            return fail(NULL, error);
    }

    if (mkdir(outdir, 0777) != 0 && errno != EEXIST)
        return fail("cannot create output directory", strerror(errno));
    int directory = open(outdir, O_RDONLY | O_DIRECTORY);
    if (directory < 0)
        return fail("cannot open output directory", strerror(errno));

    int result = EXIT_SUCCESS;
    for (size_t i = 0; i < count; ++i) {
        const char *error = stage_file(directory, archive, &targets[i]);
        if (error) {
            result = fail(targets[i].part, error);
            goto done;
        }
    }
    if (!sync_directory(directory)) {
        result = fail("cannot sync staged output directory", strerror(errno));
        goto done;
    }
    for (size_t i = 0; i < count; ++i) {
        if (renameat(directory, targets[i].part, directory, targets[i].name) != 0) {
            result = fail(targets[i].name, strerror(errno));
            goto done;
        }
        targets[i].staged = false;
    }
    if (!sync_directory(directory))
        result = fail("cannot sync output directory", strerror(errno));

done:
    for (size_t i = 0; i < count; ++i) {
        if (targets[i].staged)
            unlinkat(directory, targets[i].part, 0);
    }
    close(directory);
    return result;
}

int main(int argc, char **argv)
{
    if (argc != 3)
        return fail(NULL, "usage: pp-extract <installer.exe> <outdir> | pp-extract --list <installer.exe>");
    bool list = strcmp(argv[1], "--list") == 0;
    const char *installer = list ? argv[2] : argv[1];
    struct archive archive = {0};
    archive.exe = fopen(installer, "rb");
    if (!archive.exe)
        return fail("cannot open installer", strerror(errno));

    struct target targets[] = {
        {.name = "PPTP.EXE", .part = "PPTP.EXE.part"},
        {.name = "PPTP.BRO", .part = "PPTP.BRO.part"},
        {.name = "PPTP.ORB", .part = "PPTP.ORB.part"}
    };
    size_t count = sizeof targets / sizeof targets[0];
    unsigned char *table = NULL;
    uint64_t block_start;
    uint32_t block_size = 0, table_size;
    off_t length = file_size(archive.exe);
    const char *error = length < 0 ? "cannot determine installer size" :
        find_blocks(&archive, (uint64_t)length, &block_start, &block_size);
    if (!error)
        error = load_table(archive.exe, block_start, block_size, &table, &table_size);
    if (!error)
        error = parse_table(table, table_size, archive.data_size, list, targets, count);
    free(table);

    int result = EXIT_SUCCESS;
    if (error)
        result = fail(NULL, error);
    else if (!list)
        result = extract_files(&archive, installer, argv[2], targets, count);
    else if (fflush(stdout) != 0 || ferror(stdout))
        result = fail(NULL, "cannot write file table");

    if (archive.d01)
        fclose(archive.d01);
    fclose(archive.exe);
    return result;
}
