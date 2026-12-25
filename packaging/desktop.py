"""Check a desktop archive against the pin that was reviewed in this repository."""
import hashlib
import io
import json
import re
import tarfile

APP = "opsmaru-desktop"
ICON = "mark.svg"
# There is no build of the desktop for ARM64 Linux yet.
TARGETS = {"x86_64": "x86_64-unknown-linux-gnu"}
PLATFORM = "Ubuntu 24.04 / glibc 2.39, Wayland, Vulkan"
FIELDS = {"version", "revision", "target", "protocol", "sha256", "manifest_sha256", "libraries",
          "resources"}


def require(condition, message):
    if not condition:
        raise ValueError(message)


def sha(data):
    return hashlib.sha256(data).hexdigest()


def names(value):
    return isinstance(value, list) and value and all(isinstance(name, str) for name in value) \
        and len(set(value)) == len(value)


def check_pin(pin):
    require(isinstance(pin, dict) and set(pin) == FIELDS, "the pin has other fields than expected")
    for key, pattern in {"version": r"[0-9]+\.[0-9]+\.[0-9]+", "revision": "[0-9a-f]{40}",
                         "sha256": "[0-9a-f]{64}", "manifest_sha256": "[0-9a-f]{64}"}.items():
        require(isinstance(pin[key], str) and re.fullmatch(pattern, pin[key]), f"the pin has no valid {key}")
    require(names(pin["libraries"]) and names(pin["resources"]) and ICON in pin["resources"],
            "the pin has no valid list of libraries and resources")


def canonical(binary):
    """The only archive that is accepted for this program: one plain file."""
    output = io.BytesIO()
    with tarfile.open(fileobj=output, mode="w", format=tarfile.USTAR_FORMAT) as package:
        entry = tarfile.TarInfo(APP)
        entry.size = len(binary)
        entry.mode = 0o755
        package.addfile(entry, io.BytesIO(binary))
    return output.getvalue()


def verify(archive, manifest, pin, arch, protocol):
    """Returns the program and its icon. Reads nothing before both digests match."""
    check_pin(pin)
    require(sha(archive) == pin["sha256"], "the archive has another digest than the pin")
    require(sha(manifest) == pin["manifest_sha256"], "the manifest has another digest than the pin")

    data = json.loads(manifest)
    require(isinstance(data, dict) and type(data.get("schema")) is int and data["schema"] == 1,
            "the manifest has an unknown schema")
    require(arch in TARGETS, f"there is no desktop build for {arch} yet")
    require(pin["target"] == TARGETS[arch], f"the pin is not for {arch}")
    for key in ("target", "revision", "version", "sha256"):
        require(data[key] == pin[key], f"the manifest has another {key} than the pin")
    require(data["minimum_platform"] == PLATFORM, "the manifest has an unknown minimum platform")

    # Read only the program, and compare all bytes with an archive that has nothing else.
    size = data["executable_size"]
    require(type(size) is int and 0 < size <= len(archive) - 512, "the program has an invalid size")
    binary = archive[512:512 + size]
    require(archive == canonical(binary), f"the archive is not exactly one file {APP} with mode 0755")

    resources = data["resources"]
    require(isinstance(resources, dict), "the manifest lists no resources")
    for name in pin["resources"]:
        require(name in resources, f"missing resource: {name}")
    for name, item in resources.items():
        require(name in pin["resources"], f"unlisted resource: {name}")
        start, length = item["offset"], item["size"]
        require(type(start) is int and type(length) is int and 0 <= start < start + length <= size
                and sha(binary[start:start + length]) == item["sha256"], f"damaged resource: {name}")

    require(data["libraries"] == pin["libraries"], "the manifest has other libraries than the pin")
    require(pin["protocol"] == f"omacus-owner-v{protocol}"
            and data["protocols"] == {"omacus-owner": {"min": protocol, "max": protocol}},
            f"the desktop does not speak exactly version {protocol} of the owner protocol")
    icon = resources[ICON]
    return binary, binary[icon["offset"]:icon["offset"] + icon["size"]]
