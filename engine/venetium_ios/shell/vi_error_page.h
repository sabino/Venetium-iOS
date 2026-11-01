// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).
//
// Error pages as Chrome's (Venetium for Windows 10 Mobile's are Chrome's
// own): an icon, what went wrong in words, what to try, the error's code and a
// Reload button, in place of content_shell's line of text. A certificate's
// error is Chrome's warning ("Your connection is not private"), whose
// Advanced part goes on to the site this once (until Venetium starts again)
// or always, for the site and every subdomain of it.
//
// The pages are made in the renderer (shell_content_renderer_client.cc); the
// browser decides about certificates (shell_content_browser_client.cc). A
// page's button says what it wants on the console ("venetium:..."), which the
// tab's observer (vi_browser.mm) takes from an error page of a main frame
// only.

#ifndef VENETIUM_IOS_SHELL_VI_ERROR_PAGE_H_
#define VENETIUM_IOS_SHELL_VI_ERROR_PAGE_H_

#include <string>

#include "base/functional/callback_forward.h"
#include "content/public/browser/certificate_request_result_type.h"

class GURL;

namespace blink {
struct WebURLError;
}  // namespace blink

namespace venetium {

// The renderer's: the page for a load that failed, and for an HTTP error
// that came without a page of its own.
void MakeErrorPage(const blink::WebURLError& error, std::string* html);
void MakeHttpErrorPage(const GURL& url, int status, std::string* html);

// The browser's (its UI thread): a certificate's error passes for a site the
// user went on to (this run) or trusts (for good; not where HSTS or pinning
// is strict, as Chrome).
void AllowCertificateError(
    int cert_error,
    const GURL& url,
    bool strict_enforcement,
    base::OnceCallback<void(content::CertificateRequestResultType)> callback);
// The error page's buttons: |url|'s host for this run, or its site (the
// registrable domain, with every subdomain) always.
void AllowCertificateErrorsFor(const GURL& url, bool always);

// The error page's messages ("venetium:cert-proceed", "venetium:cert-always",
// "venetium:back").
inline constexpr char kErrorPageMessagePrefix[] = "venetium:";

}  // namespace venetium

#endif  // VENETIUM_IOS_SHELL_VI_ERROR_PAGE_H_
