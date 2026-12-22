// RawLens macOS port, adapted from src/ for Apple platforms, 2026-12-22. GPL-3.0-only.
#include "common.h"

#include <codecvt>
#include <locale>
std::wstring WidenUtf8(const std::string &s) {
    try {return std::wstring_convert<std::codecvt_utf8<wchar_t>>().from_bytes(s);}
    catch(...){return L"";}
}
std::string NarrowUtf8(const std::wstring &s){
    return std::wstring_convert<std::codecvt_utf8<wchar_t>>().to_bytes(s);
}
std::wstring FileNameOf(const std::wstring &path) {
    size_t pos = path.find_last_of(L"\\/");
    return pos == std::wstring::npos ? path : path.substr(pos + 1);
}

std::wstring FileStemOf(const std::wstring &path) {
    std::wstring name = FileNameOf(path);
    size_t pos = name.find_last_of(L'.');
    return pos == std::wstring::npos ? name : name.substr(0, pos);
}

std::wstring ExtOf(const std::wstring &path) {
    std::wstring name = FileNameOf(path);
    size_t pos = name.find_last_of(L'.');
    return pos == std::wstring::npos ? std::wstring() : name.substr(pos);
}

std::wstring ParentDir(const std::wstring &path) {
    size_t pos = path.find_last_of(L"\\/");
    if (pos == std::wstring::npos) return L"";
    if (pos == 2 && path.size() >= 3 && path[1] == L':') return path.substr(0, 3);
    return path.substr(0, pos);
}

std::wstring LowerExt(const std::wstring &path) {
    std::wstring e = ExtOf(path);
    for (auto &c : e) c = (wchar_t)towlower(c);
    return e;
}

bool IsRawExt(const std::wstring &path) {
    static const wchar_t *kExts[] = {
        L".cr3", L".cr2", L".crw", L".arw", L".srf", L".sr2", L".nef", L".nrw",
        L".raf", L".rw2", L".raw", L".rwl", L".orf", L".pef", L".dng", L".3fr",
        L".fff", L".iiq", L".mos", L".mrw", L".x3f", L".erf", L".kdc", L".dcr",
        L".srw", L".rwz", L".mef", L".srw", L".gpr", L".braw", L".ari", L".r3d"
    };
    std::wstring e = LowerExt(path);
    for (auto *x : kExts)
        if (e == x) return true;
    return false;
}

uint64_t FileSizeOnDisk(const std::wstring &path) {
    std::error_code ec;
    auto bytes=std::filesystem::file_size(NarrowUtf8(path),ec);
    return ec?0:bytes;
}

std::wstring FormatBytes(uint64_t n) {
    wchar_t buf[64];
    if (n >= (uint64_t)1 << 30)
        swprintf(buf, 64, L"%.2f GB", (double)n / (double)((uint64_t)1 << 30));
    else if (n >= (uint64_t)1 << 20)
        swprintf(buf, 64, L"%.1f MB", (double)n / (double)((uint64_t)1 << 20));
    else if (n >= 1024)
        swprintf(buf, 64, L"%.0f KB", (double)n / 1024.0);
    else
        swprintf(buf, 64, L"%llu B", (unsigned long long)n);
    return buf;
}

std::wstring FormatInt(long long n) {
    wchar_t buf[64];
    swprintf(buf, 64, L"%lld", n);
    return buf;
}

std::wstring FormatDouble(double v, int decimals) {
    wchar_t fmt[16], buf[64];
    swprintf(fmt, 16, L"%%.%df", decimals);
    swprintf(buf, 64, fmt, v);
    return buf;
}

std::wstring FormatShutter(float s) {
    wchar_t buf[64];
    if (!(s > 0.0f)) return L"—";
    if (s >= 1.0f) {
        if (s >= 10.0f) swprintf(buf, 64, L"%.0f s", s);
        else swprintf(buf, 64, L"%.1f s", s);
    } else {
        double inv = 1.0 / (double)s;
        if (inv > 0.5) {
            long long r = (long long)llround(inv);
            if (r <= 1) swprintf(buf, 64, L"%.2f s", s);
            else swprintf(buf, 64, L"1/%lld s", r);
        } else {
            swprintf(buf, 64, L"%.2f s", s);
        }
    }
    return buf;
}

std::wstring FormatAperture(float a) {
    wchar_t buf[64];
    if (!(a > 0.0f)) return L"—";
    double r = round((double)a);
    if (fabs((double)a - r) < 0.05) swprintf(buf, 64, L"f/%.0f", r);
    else swprintf(buf, 64, L"f/%.1f", (double)a);
    return buf;
}

std::wstring FormatFocal(float mm) {
    wchar_t buf[64];
    if (!(mm > 0.0f)) return L"—";
    swprintf(buf, 64, L"%.0f mm", (double)mm);
    return buf;
}

std::wstring FormatTimestamp(time_t t) {
    if (t <= 0) return L"";
    struct tm tmv;
#if defined(_WIN32)
    localtime_s(&tmv, &t);
#else
    localtime_r(&t, &tmv);
#endif
    wchar_t buf[64];
    wcsftime(buf, 64, L"%Y-%m-%d %H:%M:%S", &tmv);
    return buf;
}

std::wstring TrimWs(const std::wstring &s) {
    size_t a = 0, b = s.size();
    while (a < b && iswspace(s[a])) ++a;
    while (b > a && iswspace(s[b - 1])) --b;
    return s.substr(a, b - a);
}

std::wstring TruncateText(const std::wstring &s, size_t maxChars) {
    if (s.size() <= maxChars) return s;
    if (maxChars <= 1) return L"…";
    return s.substr(0, maxChars - 1) + L"…";
}

std::wstring ExifText(const char *s, size_t cap) {
    if (!s) return L"";
    size_t n = 0;
    while (n < cap && s[n]) ++n;
    std::string v(s, n);
    std::wstring w = TrimWs(WidenUtf8(v));
    return w;
}

