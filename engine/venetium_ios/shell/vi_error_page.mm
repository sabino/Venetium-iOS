// Copyright 2026 The Venetium-iOS Authors. GPL-3.0 (see LICENSE).

#include "venetium_ios/shell/vi_error_page.h"

#import <Foundation/Foundation.h>

#include <set>
#include <utility>

#include "base/functional/callback.h"
#include "base/logging.h"
#include "base/no_destructor.h"
#include "base/strings/escape.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/string_util.h"
#include "base/strings/sys_string_conversions.h"
#include "net/base/net_errors.h"
#include "net/base/registry_controlled_domains/registry_controlled_domain.h"
#include "third_party/blink/public/platform/web_url.h"
#include "third_party/blink/public/platform/web_url_error.h"
#include "url/gurl.h"
#import "venetium_ios/shell/vi_store.h"
#import "venetium_ios/shell/vi_strings.h"

namespace venetium {

namespace {

// Chrome's error page, as on a phone: the icon, the heading, what happened,
// what to try, the code, the buttons.
constexpr char kTemplate[] = R"html(<!doctype html>
<html lang="{{LANG}}" dir="{{DIR}}" class="{{THEME}}"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>{{TITLE}}</title>
<style>
html { -webkit-text-size-adjust: 100%; }
body { margin: 0; background: #fff; color: #5f6368; word-wrap: break-word;
       font: 15px/1.55 "Helvetica Neue", Helvetica, Arial, sans-serif; }
.dark body { background: #000; color: #9aa0a6; }
.box { max-width: 520px; margin: 0 auto; padding: 56px 24px 32px; }
.icon { width: 72px; height: 72px; margin-bottom: 32px; color: #5f6368; }
.dark .icon { color: #9aa0a6; }
h1 { color: #202124; font-size: 24px; font-weight: normal; line-height: 1.3;
     margin: 0 0 16px; }
.dark h1, .dark b { color: #e8eaed; }
b { color: #202124; }
p { margin: 0 0 12px; }
ul { margin: 4px 0 12px; padding-left: 22px; }
.code { font-size: 12px; text-transform: uppercase; margin-top: 20px;
        letter-spacing: 0.3px; }
.buttons { margin-top: 36px; overflow: hidden; }
button { font: bold 14px "Helvetica Neue", Helvetica, Arial, sans-serif;
         border-radius: 4px; padding: 10px 20px; -webkit-appearance: none; }
.primary { float: right; background: #1a73e8; color: #fff; border: 0; }
.secondary { float: left; background: none; color: #1a73e8;
             border: 1px solid #dadce0; }
.dark .primary { background: #8ab4f8; color: #202124; }
.dark .secondary { color: #8ab4f8; border-color: #5f6368; }
.wide { float: none; display: block; width: 100%; margin-top: 12px;
        text-align: left; }
#details { display: none; margin-top: 28px; }
[dir=rtl] ul { padding-left: 0; padding-right: 22px; }
[dir=rtl] .primary { float: left; }
[dir=rtl] .secondary { float: right; }
[dir=rtl] .wide { float: none; text-align: right; }
</style></head>
<body><div class="box">
<div class="icon">{{ICON}}</div>
<h1>{{HEADING}}</h1>
{{BODY}}
<div class="code">{{CODE}}</div>
<div class="buttons">{{BUTTONS}}</div>
{{DETAILS}}
</div>
<script>
function send(what) { console.log('venetium:' + what); }
function advanced() {
  document.getElementById('details').style.display = 'block';
  document.getElementById('advanced').style.display = 'none';
}
var now = document.getElementById('now');
if (now) now.textContent = new Date().toLocaleString();
</script>
</body></html>)html";

// The icons, as Chrome's in shape: a page that went wrong, no network, a
// warning, a shield.
constexpr char kPageIcon[] =
    R"(<svg viewBox="0 0 72 72" width="72" height="72"><g fill="none" )"
    R"(stroke="currentColor" stroke-width="4" stroke-linejoin="round" )"
    R"(stroke-linecap="round"><path d="M18 8h26l14 14v42H18z"/>)"
    R"(<path d="M44 8v14h14"/><path d="M28 54q10-8 20 0"/></g>)"
    R"(<circle cx="30" cy="38" r="3" fill="currentColor"/>)"
    R"(<circle cx="46" cy="38" r="3" fill="currentColor"/></svg>)";
constexpr char kOfflineIcon[] =
    R"(<svg viewBox="0 0 72 72" width="72" height="72"><g fill="none" )"
    R"(stroke="currentColor" stroke-width="4" stroke-linecap="round">)"
    R"(<path d="M10 28q26-22 52 0"/><path d="M19 38q17-14 34 0"/>)"
    R"(<path d="M28 48q8-6 16 0"/><path d="M12 12l48 48"/></g>)"
    R"(<circle cx="36" cy="58" r="4" fill="currentColor"/></svg>)";
constexpr char kWarningIcon[] =
    R"(<svg viewBox="0 0 72 72" width="72" height="72">)"
    R"(<path d="M36 8L66 62H6z" fill="#d93025" stroke="#d93025" )"
    R"(stroke-width="4" stroke-linejoin="round"/>)"
    R"(<rect x="33" y="26" width="6" height="20" rx="2" fill="#fff"/>)"
    R"(<circle cx="36" cy="53" r="3.5" fill="#fff"/></svg>)";
constexpr char kShieldIcon[] =
    R"(<svg viewBox="0 0 72 72" width="72" height="72"><path d="M36 8l24 9v16)"
    R"(c0 15-10 26-24 31C22 59 12 48 12 33V17z" fill="none" )"
    R"(stroke="currentColor" stroke-width="4" stroke-linejoin="round"/></svg>)";

void Replace(std::string* text, std::string_view from, std::string_view to) {
  base::ReplaceSubstringsAfterOffset(text, 0, from, to);
}

// The page's words in the interface's language (vi_strings.h), as HTML; a
// string's %@ is |value|, HTML already (a host in bold).
std::string T(const char* text) {
  return base::EscapeForHTML(Localized(text));
}

std::string T(const char* text, const std::string& value) {
  std::string html = T(text);
  Replace(&html, "%@", value);
  return html;
}

// A string T() translates later, marked for tools/build-l10n.py.
constexpr const char* Phrase(const char* text) {
  return text;
}

std::string Bold(const std::string& html) {
  return "<b>" + html + "</b>";
}

std::string Paragraph(const std::string& html) {
  return "<p>" + html + "</p>";
}

std::string ReloadButton() {
  return R"html(<button class="primary" onclick="location.reload()">)html" +
         T("Reload") + "</button>";
}

struct Page {
  std::string icon = kPageIcon;
  std::string heading;
  std::string body;
  std::string code;
  std::string buttons = ReloadButton();
  std::string details;
};

std::string Render(const GURL& url, const Page& page) {
  std::string html = kTemplate;
  Replace(&html, "{{LANG}}", base::SysNSStringToUTF8(VICurrentLanguage()));
  Replace(&html, "{{DIR}}", VILanguageIsRightToLeft() ? "rtl" : "ltr");
  Replace(&html, "{{THEME}}", [VIStore sharedStore].darkTheme ? "dark" : "");
  Replace(&html, "{{TITLE}}", base::EscapeForHTML(url.host().empty()
                                                      ? url.possibly_invalid_spec()
                                                      : std::string(url.host())));
  Replace(&html, "{{ICON}}", page.icon);
  Replace(&html, "{{HEADING}}", page.heading);
  Replace(&html, "{{BODY}}", page.body);
  Replace(&html, "{{CODE}}", page.code);
  Replace(&html, "{{BUTTONS}}", page.buttons);
  Replace(&html, "{{DETAILS}}", page.details);
  return html;
}

std::string TryConnection() {
  return Paragraph(T("Try:")) + "<ul><li>" +
         T("Checking the connection (Wi-Fi, a VPN)") + "</li><li>" +
         T("Checking the proxy, the firewall and the DNS") + "</li></ul>";
}

// Chrome's warning for a certificate's error, with what Advanced shows.
std::string SiteOf(const std::string& host);

Page CertificatePage(int reason, const std::string& host) {
  Page page;
  page.icon = kWarningIcon;
  page.heading = T("Your connection is not private");
  page.body = Paragraph(
      T("Attackers might be trying to steal your information from %@ (for "
        "example, passwords, messages or credit cards).",
        Bold(host)));
  page.code = "NET::" + net::ErrorToShortString(reason);
  page.buttons =
      R"html(<button class="secondary" id="advanced" onclick="advanced()">)html" +
      T("Advanced") +
      R"html(</button><button class="primary" onclick="send('back')">)html" +
      T("Back to safety") + "</button>";
  const char* why;
  std::string more;
  switch (reason) {
    case net::ERR_CERT_AUTHORITY_INVALID:
      why = Phrase("This server could not prove that it is %@: its security "
                   "certificate is not trusted by this device. An older iOS "
                   "may not know the authority that signed it.");
      break;
    case net::ERR_CERT_COMMON_NAME_INVALID:
      why = Phrase("This server could not prove that it is %@: its security "
                   "certificate is from another domain.");
      break;
    case net::ERR_CERT_DATE_INVALID:
      why = Phrase("This server could not prove that it is %@: its security "
                   "certificate has expired or is not valid yet.");
      more = " " + T("The device's clock may be wrong: it says %@.",
                     "<span id=\"now\"></span>");
      break;
    case net::ERR_CERT_REVOKED:
      why = Phrase("This server could not prove that it is %@: its security "
                   "certificate has been revoked.");
      break;
    case net::ERR_CERT_WEAK_SIGNATURE_ALGORITHM:
    case net::ERR_CERT_WEAK_KEY:
      why = Phrase("This server could not prove that it is %@: its security "
                   "certificate is signed with a weak algorithm.");
      break;
    default:
      why = Phrase("This server could not prove that it is %@: its security "
                   "certificate has errors.");
      break;
  }
  page.details =
      "<div id=\"details\">" +
      Paragraph(T(why, Bold(host)) + more + " " +
                T("This may be caused by a misconfiguration or by an "
                  "attacker intercepting your connection.")) +
      R"html(<button class="secondary wide" onclick="send('cert-proceed')">)html" +
      T("Proceed to %@ (unsafe), until Venetium starts again", host) +
      R"html(</button><button class="secondary wide" onclick="send('cert-always')">)html" +
      T("Always trust %@ and all of its subdomains", SiteOf(host)) +
      "</button></div>";
  return page;
}

std::string SiteOf(const std::string& host) {
  std::string site = net::registry_controlled_domains::GetDomainAndRegistry(
      host, net::registry_controlled_domains::INCLUDE_PRIVATE_REGISTRIES);
  return site.empty() ? host : site;
}

// The hosts gone on to this run.
std::set<std::string>& SessionHosts() {
  static base::NoDestructor<std::set<std::string>> hosts;
  return *hosts;
}

bool CertificateErrorsAllowed(const GURL& url) {
  std::string host(url.host());
  if (SessionHosts().contains(host)) {
    return true;
  }
  for (NSString* site in [[VIStore sharedStore] certExceptions]) {
    std::string domain = base::SysNSStringToUTF8(site);
    if (host == domain || base::EndsWith(host, "." + domain)) {
      return true;
    }
  }
  return false;
}

}  // namespace

void MakeErrorPage(const blink::WebURLError& error, std::string* html) {
  GURL url(error.url());
  int reason = error.reason();
  std::string host =
      base::EscapeForHTML(url.host().empty() ? url.possibly_invalid_spec()
                                             : std::string(url.host()));
  if (net::IsCertificateError(reason)) {
    *html = Render(url, CertificatePage(reason, host));
    return;
  }
  Page page;
  page.code = net::ErrorToShortString(reason);
  page.heading = T("This site can’t be reached");
  switch (reason) {
    case net::ERR_NAME_NOT_RESOLVED:
    case net::ERR_NAME_RESOLUTION_FAILED:
      page.body = Paragraph(T("The server IP address of %@ could not be "
                              "found.",
                              Bold(host))) +
                  TryConnection();
      break;
    case net::ERR_CONNECTION_REFUSED:
      page.body = Paragraph(T("%@ refused to connect.", Bold(host))) +
                  TryConnection();
      break;
    case net::ERR_CONNECTION_TIMED_OUT:
    case net::ERR_TIMED_OUT:
      page.body = Paragraph(T("%@ took too long to respond.", Bold(host))) +
                  TryConnection();
      break;
    case net::ERR_CONNECTION_RESET:
    case net::ERR_CONNECTION_ABORTED:
      page.body = Paragraph(T("The connection was reset.")) + TryConnection();
      break;
    case net::ERR_INTERNET_DISCONNECTED:
      page.icon = kOfflineIcon;
      page.heading = T("No internet");
      page.body = Paragraph(T("The device is not connected to the internet.")) +
                  TryConnection();
      break;
    case net::ERR_NETWORK_CHANGED:
    case net::ERR_NETWORK_IO_SUSPENDED:
    case net::ERR_ADDRESS_UNREACHABLE:
    case net::ERR_NETWORK_ACCESS_DENIED:
    case net::ERR_PROXY_CONNECTION_FAILED:
    case net::ERR_TUNNEL_CONNECTION_FAILED:
      page.icon = kOfflineIcon;
      page.heading = T("Your connection was interrupted");
      page.body = Paragraph(T("The connection to %@ was interrupted.",
                              Bold(host))) +
                  TryConnection();
      break;
    case net::ERR_EMPTY_RESPONSE:
    case net::ERR_CONNECTION_CLOSED:
      page.heading = T("This page isn’t working");
      page.body = Paragraph(T("%@ didn’t send any data.", Bold(host)));
      break;
    case net::ERR_INVALID_RESPONSE:
    case net::ERR_INVALID_HTTP_RESPONSE:
    case net::ERR_CONTENT_DECODING_FAILED:
      page.heading = T("This page isn’t working");
      page.body = Paragraph(T("%@ sent an invalid response.", Bold(host)));
      break;
    case net::ERR_TOO_MANY_REDIRECTS:
      page.heading = T("This page isn’t working");
      page.body =
          Paragraph(T("%@ redirected you too many times.", Bold(host))) +
          Paragraph(T("Try clearing its cookies: the menu, “Clear browsing "
                      "data”."));
      break;
    case net::ERR_SSL_PROTOCOL_ERROR:
    case net::ERR_SSL_VERSION_OR_CIPHER_MISMATCH:
    case net::ERR_BAD_SSL_CLIENT_AUTH_CERT:
    case net::ERR_SSL_OBSOLETE_CIPHER:
      page.heading = T("This site can’t provide a secure connection");
      page.body = Paragraph(T("%@ sent an invalid response, or uses a "
                              "protocol Venetium does not.",
                              Bold(host)));
      break;
    case net::ERR_FILE_NOT_FOUND:
    case net::ERR_ACCESS_DENIED:
      page.heading = T("Your file couldn’t be accessed");
      page.body = Paragraph(T("It may have been moved, edited or deleted."));
      break;
    case net::ERR_BLOCKED_BY_CLIENT:
      page.icon = kShieldIcon;
      page.heading = T("This page has been blocked");
      page.body = Paragraph(T("Venetium’s ad blocker blocked %@. The menu’s "
                              "“Block ads” turns it off for a site.",
                              Bold(host)));
      break;
    case net::ERR_BLOCKED_BY_RESPONSE:
      page.body = Paragraph(T("%@ refused to connect.", Bold(host)));
      break;
    default:
      page.body = Paragraph(
          T("The page at %@ could not be loaded.",
            Bold(base::EscapeForHTML(url.possibly_invalid_spec()))));
      break;
  }
  *html = Render(url, page);
}

void MakeHttpErrorPage(const GURL& url, int status, std::string* html) {
  Page page;
  std::string host = base::EscapeForHTML(url.host());
  page.code = T("HTTP ERROR %@", base::NumberToString(status));
  if (status == 404) {
    page.heading = T("This page can’t be found");
    page.body = Paragraph(
        T("No webpage was found for the web address: %@",
          Bold(base::EscapeForHTML(url.possibly_invalid_spec()))));
  } else if (status >= 500) {
    page.heading = T("This page isn’t working");
    page.body = Paragraph(
        T("%@ is currently unable to handle this request.", Bold(host)));
  } else {
    page.heading = T("This page isn’t working");
    page.body =
        Paragraph(T("If the problem continues, contact the site owner."));
  }
  *html = Render(url, page);
}

void AllowCertificateError(
    int cert_error,
    const GURL& url,
    bool strict_enforcement,
    base::OnceCallback<void(content::CertificateRequestResultType)> callback) {
  bool allow = !strict_enforcement && CertificateErrorsAllowed(url);
  if (allow) {
    LOG(WARNING) << "vi: certificate error " << net::ErrorToShortString(cert_error)
                 << " passed for " << url.host() << " (an exception)";
  }
  std::move(callback).Run(allow ? content::CERTIFICATE_REQUEST_RESULT_TYPE_CONTINUE
                                : content::CERTIFICATE_REQUEST_RESULT_TYPE_DENY);
}

void AllowCertificateErrorsFor(const GURL& url, bool always) {
  std::string host(url.host());
  if (host.empty()) {
    return;
  }
  if (always) {
    [[VIStore sharedStore]
        addCertException:base::SysUTF8ToNSString(SiteOf(host))];
  } else {
    SessionHosts().insert(host);
  }
}

}  // namespace venetium
