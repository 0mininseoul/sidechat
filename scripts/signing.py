"""Choose how the native host is signed."""
import re


def signing_identity(listing, override):
    """SIDECHAT_CODESIGN_IDENTITY if set (empty means ad hoc), else the first Apple Development identity, else ad hoc.

    macOS keeps Accessibility and Screen Recording permissions against the app's code requirement. An ad hoc
    signature's requirement is its hash, which changes on every build; a certificate's stays the same."""
    if override is not None:
        return override or '-'
    found = re.findall(r'"(Apple Development: [^"]+)"', listing)
    return found[0] if found else '-'


def release_identity(listing, override):
    """SIDECHAT_RELEASE_IDENTITY if set, else the first Developer ID Application identity. Notarization accepts nothing else."""
    if override:
        return override
    found = re.findall(r'"(Developer ID Application: [^"]+)"', listing)
    if not found:
        raise SystemExit('No Developer ID Application identity; a release cannot be notarized')
    return found[0]
