BEGIN {
    FS = "|"
    while ((getline row < catalog) > 0) {
        n = split(row, fields, "|")
        routes[fields[3]] = fields[4]
        known[fields[3]] = 1
    }
    close(catalog)
}
function quote(s) { gsub(/'/, "'\\''", s); return "'" s "'" }
function normalize(path,    parts, count, i, depth, result) {
    count = split(path, parts, "/"); depth = 0
    for (i = 1; i <= count; i++) {
        if (parts[i] == "" || parts[i] == ".") continue
        if (parts[i] == "..") { if (!depth) return ""; depth-- }
        else stack[++depth] = parts[i]
    }
    result = ""
    for (i = 1; i <= depth; i++) result = result (i > 1 ? "/" : "") stack[i]
    return result
}
function fail(message) { print source ": " message > "/dev/stderr"; failed = 1 }
function has_fragment(file, fragment,    line, found) {
    found = 0
    while ((getline line < file) > 0) if (index(line, "id=\"" fragment "\"")) { found = 1; break }
    close(file)
    return found
}
function link(url, attr,    path, fragment, target, dir, html, command, result, indexhash) {
    if (url ~ /^(https?:|mailto:|tel:|\/\/)/) return url
    if (url ~ /^[A-Za-z][A-Za-z0-9+.-]*:/) { fail("unsupported URL: " url); return url }
    indexhash = index(url, "#")
    fragment = indexhash ? substr(url, indexhash + 1) : ""
    path = indexhash ? substr(url, 1, indexhash - 1) : url
    if (index(path, "?")) { fail("unsupported query in local URL: " url); return url }
    if (path ~ /^\//) { fail("absolute local URL: " url); return url }
    dir = source; sub(/[^\/]*$/, "", dir)
    target = path == "" ? source : normalize(dir path)
    if (target == "" || system("test -e " quote(root "/" target)) != 0) {
        fail("missing target: " url); return url
    }
    if (known[target]) {
        html = fragments "/" target ".html"
        result = "/bloodapi/" (routes[target] == "" ? "" : routes[target] "/")
    } else if (target ~ /^docs\/assets\//) {
        html = ""
        result = "/bloodapi/" substr(target, 6)
    } else if (attr == "src") {
        html = ""
        result = "/bloodapi/repository-assets/" target
        dir = output "/bloodapi/repository-assets/" target
        sub(/[^\/]*$/, "", dir)
        if (system("mkdir -p " quote(dir) " && cp " quote(root "/" target) " " quote(output "/bloodapi/repository-assets/" target)) != 0)
            fail("cannot copy asset: " url)
    } else {
        html = ""
        if (system("test -d " quote(root "/" target)) == 0)
            result = "https://github.com/edwinjosechittilappilly/bloodapi/tree/trunk/" target
        else
            result = "https://github.com/edwinjosechittilappilly/bloodapi/blob/trunk/" target
        if (fragment != "" && target ~ /\.md$/) {
            html = scratch "/external.html"
            command = quote(renderer) " " quote(root "/" target) " > " quote(html)
            if (system(command) != 0) { fail("cannot render target: " target); return url }
        }
    }
    if (fragment != "") {
        if (html == "" || !has_fragment(html, fragment)) fail("missing fragment: " url)
        result = result "#" fragment
    }
    return result
}
{
    line = $0; out = ""
    while (match(line, /(href|src)="[^"]*"/)) {
        part = substr(line, RSTART, RLENGTH)
        equal = index(part, "=")
        attr = substr(part, 1, equal - 1)
        url = substr(part, equal + 2, length(part) - equal - 2)
        out = out substr(line, 1, RSTART - 1) attr "=\"" link(url, attr) "\""
        line = substr(line, RSTART + RLENGTH)
    }
    print out line
}
END { if (failed) exit 1 }
