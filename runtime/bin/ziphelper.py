import sys, os, zipfile

def die(m):
    sys.stderr.write(str(m) + "\n")
    sys.exit(1)

def load(zp):
    with zipfile.ZipFile(zp) as z:
        return z.namelist(), {n: z.read(n) for n in z.namelist()}

def save(zp, items):
    tmp = zp + ".tmp"
    with zipfile.ZipFile(tmp, "w", zipfile.ZIP_DEFLATED) as z:
        for n, d in items:
            z.writestr(n, d)
    os.replace(tmp, zp)

def main():
    a = sys.argv
    if len(a) < 2:
        die("usage: ziphelper.py create|delete|replace ...")
    op = a[1]
    if op == "create":
        if len(a) != 4: die("usage: ziphelper.py create <dest.zip> <src>")
        dest, src = a[2], a[3]
        if not os.path.exists(src): die("ziphelper: src not found: " + src)
        if os.path.abspath(src) == os.path.abspath(dest): die("ziphelper: dest == src")
        try:
            with zipfile.ZipFile(dest, "a", zipfile.ZIP_DEFLATED) as z:
                if os.path.isdir(src):
                    n = 0
                    for root, dirs, files in os.walk(src):
                        for f in files:
                            z.write(os.path.join(root, f)); n += 1
                    print("added %d files" % n)
                else:
                    z.write(src); print("added 1 file")
        except Exception as e:
            die("ziphelper: " + str(e))
    elif op == "delete":
        if len(a) != 4: die("usage: ziphelper.py delete <zip> <entry>")
        zp, entry = a[2], a[3]
        if not os.path.exists(zp): die("ziphelper: zip not found: " + zp)
        try:
            names, data = load(zp)
            if entry not in names: die("ziphelper: entry not found: " + entry)
            save(zp, [(n, data[n]) for n in names if n != entry])
            print("deleted " + entry)
        except Exception as e:
            die("ziphelper: " + str(e))
    elif op == "replace":
        if len(a) != 4: die("usage: ziphelper.py replace <zip> <src>")
        zp, src = a[2], a[3]
        if not os.path.exists(zp): die("ziphelper: zip not found: " + zp)
        if not os.path.exists(src): die("ziphelper: src not found: " + src)
        base = os.path.basename(src)
        try:
            names, data = load(zp)
            items = [(n, data[n]) for n in names if n != base]
            with open(src, "rb") as f:
                items.append((base, f.read()))
            save(zp, items)
            print("replaced " + base)
        except Exception as e:
            die("ziphelper: " + str(e))
    else:
        die("ziphelper: unknown op " + op)

main()
