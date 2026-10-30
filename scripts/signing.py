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
