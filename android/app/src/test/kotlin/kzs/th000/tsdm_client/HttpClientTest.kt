package kzs.th000.tsdm_client

import java.io.IOException
import java.net.URLDecoder
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.runBlocking
import mockwebserver3.MockResponse
import mockwebserver3.MockWebServer
import mockwebserver3.SocketEffect
import okhttp3.HttpUrl.Companion.toHttpUrl
import org.junit.Assert.*
import org.junit.Test

/** Exercises the actual app transport; a mocked Dart callback cannot detect OkHttp replays. */
class HttpClientTest {
    private val form = hashMapOf(
        "bankid" to "1",
        "action" to "cur",
        "banknum" to "12",
        "op" to "in",
        "bankpass" to "synthetic secret + & 測試",
    )

    @Test fun singleAttemptPreservesFormEncoding() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse(body = "Response is not a confirmation"))
            server.start()
            HttpClient.postForm(server.url("/bank").toString(), hashMapOf(), form, singleAttempt = true).use {
                assertEquals(200, it.code)
            }
            val request = requireNotNull(server.takeRequest(1, TimeUnit.SECONDS))
            assertEquals("POST", request.method)
            assertEquals("application/x-www-form-urlencoded", request.headers["Content-Type"])
            val decoded = requireNotNull(request.body).utf8().split('&').associate { part ->
                val (key, value) = part.split('=', limit = 2)
                URLDecoder.decode(key, "UTF-8") to URLDecoder.decode(value, "UTF-8")
            }
            assertEquals(form, decoded)
            assertEquals(1, server.requestCount)
        }
    }

    @Test fun singleAttemptDoesNotReplay408() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse(code = 408))
            server.enqueue(MockResponse(body = "Would be a second transaction"))
            server.start()
            HttpClient.postForm(server.url("/bank").toString(), hashMapOf(), form, singleAttempt = true).use {
                assertEquals(408, it.code)
            }
            assertEquals(1, server.requestCount)
        }
    }

    @Test fun singleAttemptDoesNotReplay503EvenWhenTheServerRequestsImmediateRetry() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse.Builder().code(503).addHeader("Retry-After", "0").build())
            server.enqueue(MockResponse(body = "Would be a second transaction"))
            server.start()
            HttpClient.postForm(server.url("/bank").toString(), hashMapOf(), form, singleAttempt = true).use {
                assertEquals(503, it.code)
            }
            assertEquals(1, server.requestCount)
        }
    }

    @Test fun singleAttemptDoesNotFollowAnyRedirectIncludingBodyPreservingRedirects() = runBlocking {
        for (status in listOf(301, 302, 303, 307, 308)) {
            MockWebServer().use { server ->
                server.enqueue(MockResponse.Builder().code(status).addHeader("Location", "/replay").build())
                server.enqueue(MockResponse(body = "Must not be requested"))
                server.start()
                HttpClient.postForm(server.url("/bank").toString(), hashMapOf(), form, singleAttempt = true).use {
                    assertEquals(status, it.code)
                }
                assertEquals("Redirect $status must not cause another request", 1, server.requestCount)
                assertEquals("/bank", server.takeRequest(1, TimeUnit.SECONDS)?.target)
            }
        }
    }

    // The product read of the forms plugin answers once it is done (the plugin's own page waits 75 s for it): it gets the
    // time, and is still sent once; every other form keeps the 10 s it always had. The url is read as one, not searched.
    @Test fun theProductReadOfTheFormsPluginWaitsAsLongAsThePluginMayTake() {
        val read = HttpClient.postFormClient("https://www.forum.test/plugin.php?id=formpost:fetch", singleAttempt = true)
        assertTrue(read.readTimeoutMillis >= 75_000)
        assertFalse(read.retryOnConnectionFailure)
        assertFalse(read.followRedirects)
        assertTrue(HttpClient.isFormPostRead("https://www.forum.test/plugin.php?id=formpost%3Afetch"))
        for (url in listOf(
            "https://www.forum.test/plugin.php?id=formpost:preview",
            "https://www.forum.test/plugin.php?id=formpost:app&op=form&fid=7",
            "https://www.forum.test/forum.php?mod=post&action=newthread&fid=7&url=id%3Dformpost%3Afetch",
        )) {
            assertFalse(url, HttpClient.isFormPostRead(url))
            assertEquals(url, 60_000, HttpClient.postFormClient(url, singleAttempt = true).readTimeoutMillis)
        }
        assertEquals(10_000, HttpClient.postFormClient("https://www.forum.test/forum.php", singleAttempt = false).readTimeoutMillis)
    }

    // Through the app's transport: a product read answered after the 10 s a page read waits still comes back, and is
    // sent once.
    @Test fun theProductReadOfTheFormsPluginIsAnsweredAfterTheTimeOfOtherForms() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse.Builder().headersDelay(11, TimeUnit.SECONDS).body("{\"ok\":1}").build())
            server.start()
            val read = hashMapOf("url" to "https://www.example.com/product/1000")
            HttpClient.postForm(server.url("/plugin.php?id=formpost:fetch").toString(), hashMapOf(), read, singleAttempt = true).use {
                assertEquals(200, it.code)
            }
            assertEquals(1, server.requestCount)
        }
    }

    // A write is sent once, and its answer is the only way to know whether the forum took it: a form, an upload and a
    // GET that writes all wait for an answer that comes after the 10 s a page read gives up after. Sent once each.
    @Test fun aWriteWaitsForAnAnswerThatTakesItsTime() = runBlocking {
        val servers = List(3) { MockWebServer() }
        try {
            servers.forEach { server ->
                server.enqueue(MockResponse.Builder().headersDelay(11, TimeUnit.SECONDS).body("ok").build())
                server.start()
            }
            val (form, upload, vote) = servers
            val answers = listOf(
                async { HttpClient.postForm(form.url("/forum.php?mod=post&action=newthread&fid=7").toString(), hashMapOf(), this@HttpClientTest.form, singleAttempt = true).use { it.code } },
                async { HttpClient.postMultipart(upload.url("/misc.php?mod=swfupload").toString(), body = mapOf("uid" to "1000"), singleAttempt = true).use { it.code } },
                async { HttpClient.get(vote.url("/forum.php?mod=misc&action=debatevote").toString(), hashMapOf(), singleAttempt = true).use { it.code } },
            ).awaitAll()
            assertEquals(listOf(200, 200, 200), answers)
            servers.forEach { assertEquals(1, it.requestCount) }
        } finally {
            servers.forEach { it.close() }
        }
    }

    @Test fun unreachableHostsAreToldApartFromOtherFailures() = runBlocking {
        fun codeOf(block: suspend () -> Unit): String {
            val error = runCatching { runBlocking { block() } }.exceptionOrNull()
            assertNotNull("the request must fail", error)
            return HttpClient.errorCode(error as Exception)
        }

        // Nothing listens on the port any more: the connection is refused.
        val port = MockWebServer().use { server ->
            server.start()
            server.port
        }
        assertEquals("KT_HTTP_UNREACHABLE", codeOf { HttpClient.get("http://localhost:$port/forum.php", hashMapOf()).close() })
        // A name that never resolves (`.invalid` is reserved for that).
        assertEquals("KT_HTTP_UNREACHABLE", codeOf { HttpClient.get("http://forum.invalid/forum.php", hashMapOf()).close() })

        // Connected, then the socket closed before the answer: the forum was reached.
        MockWebServer().use { server ->
            repeat(3) { server.enqueue(MockResponse.Builder().onResponseStart(SocketEffect.CloseSocket()).build()) }
            server.start()
            assertEquals("KT_HTTP_ERROR", codeOf { HttpClient.get(server.url("/forum.php").toString(), hashMapOf()).close() })
        }

        assertEquals("KT_HTTP_UNREACHABLE", HttpClient.errorCode(java.net.SocketTimeoutException("failed to connect to /x (port 443) after 10000ms")))
        assertEquals("KT_HTTP_ERROR", HttpClient.errorCode(java.net.SocketTimeoutException("timeout")))
        assertEquals("KT_HTTP_ERROR", HttpClient.errorCode(java.net.SocketException("Connection reset")))
        assertEquals("KT_HTTP_ERROR", HttpClient.errorCode(javax.net.ssl.SSLHandshakeException("bad certificate")))
    }

    @Test fun losingTheResponseAfterReceivingTheFormDoesNotResendIt() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse.Builder().onResponseStart(SocketEffect.CloseSocket()).build())
            server.enqueue(MockResponse(body = "Would be a second transaction"))
            server.start()
            try {
                HttpClient.postForm(server.url("/bank").toString(), hashMapOf(), form, singleAttempt = true).close()
                fail("The lost response must be reported to the caller for GET-only reconciliation")
            } catch (_: IOException) {
                // The server has the POST body, but the caller cannot know whether it was accepted.
            }
            val request = requireNotNull(server.takeRequest(1, TimeUnit.SECONDS))
            assertEquals("POST", request.method)
            assertTrue(requireNotNull(request.body).utf8().contains("banknum=12"))
            assertEquals(1, server.requestCount)
        }
    }

    @Test fun singleAttemptGetIsNotReplayedNorRedirected() = runBlocking {
        // A GET that writes (a debate vote) is sent once: a lost response is reported, a redirect is not followed.
        MockWebServer().use { server ->
            server.enqueue(MockResponse.Builder().onResponseStart(SocketEffect.CloseSocket()).build())
            server.enqueue(MockResponse(body = "Would be a second vote"))
            server.start()
            try {
                HttpClient.get(server.url("/vote?stand=1").toString(), hashMapOf(), singleAttempt = true).close()
                fail("The lost response must be reported to the caller")
            } catch (_: IOException) {
                // The forum may have counted the vote: only reading the page tells.
            }
            assertEquals(1, server.requestCount)
        }
        MockWebServer().use { server ->
            server.enqueue(MockResponse.Builder().code(302).addHeader("Location", "/replay").build())
            server.enqueue(MockResponse(body = "Must not be requested"))
            server.start()
            HttpClient.get(server.url("/vote?stand=1").toString(), hashMapOf(), singleAttempt = true).use {
                assertEquals(302, it.code)
            }
            assertEquals(1, server.requestCount)
        }
    }

    @Test fun ordinaryFormsKeepTheirExisting503RetryBehavior() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse.Builder().code(503).addHeader("Retry-After", "0").build())
            server.enqueue(MockResponse(body = "Retried ordinary form"))
            server.start()
            HttpClient.postForm(server.url("/ordinary").toString(), hashMapOf(), hashMapOf("field" to "value")).use {
                assertEquals(200, it.code)
            }
            assertEquals(2, server.requestCount)
        }
    }

    @Test fun ordinaryFormsKeepTheirExistingRedirectBehavior() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse.Builder().code(303).addHeader("Location", "/result").build())
            server.enqueue(MockResponse(body = "Ordinary form result"))
            server.start()
            HttpClient.postForm(server.url("/ordinary").toString(), hashMapOf(), hashMapOf("field" to "value")).use {
                assertEquals(200, it.code)
            }
            assertEquals("POST", server.takeRequest(1, TimeUnit.SECONDS)?.method)
            val result = requireNotNull(server.takeRequest(1, TimeUnit.SECONDS))
            assertEquals("GET", result.method)
            assertEquals("/result", result.target)
            assertEquals(2, server.requestCount)
        }
    }

    private val sessionHeaders = hashMapOf(
        "Cookie" to "s_auth=synthetic",
        "X-Tsdmapp-Device" to "synthetic-device",
        "X-Tsdmapp-Other" to "synthetic",
        "Accept" to "text/html",
    )

    @Test fun aRedirectOnTheSameHostKeepsTheSessionHeaders() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse.Builder().code(302).addHeader("Location", "/next").build())
            server.enqueue(MockResponse.Builder().addHeader("Set-Cookie", "s_last=1").body("page").build())
            server.start()
            HttpClient.get("http://localhost:${server.port}/forum.php", sessionHeaders).use {
                assertEquals(200, it.code)
                assertEquals("s_last=1", it.headers["Set-Cookie"])
            }
            server.takeRequest(1, TimeUnit.SECONDS)
            val next = requireNotNull(server.takeRequest(1, TimeUnit.SECONDS))
            assertEquals("/next", next.target)
            assertEquals("s_auth=synthetic", next.headers["Cookie"])
            assertEquals("synthetic-device", next.headers["X-Tsdmapp-Device"])
        }
    }

    @Test fun aRedirectToAnotherHostDropsTheSessionHeadersAndItsCookies() = runBlocking {
        MockWebServer().use { other ->
            other.enqueue(MockResponse.Builder().addHeader("Set-Cookie", "s_auth=foreign").body("file").build())
            other.start()
            MockWebServer().use { forum ->
                // Another host name for the same machine: `localhost` asked for, `127.0.0.1` redirected to.
                forum.enqueue(
                    MockResponse.Builder().code(302).addHeader("Location", "http://127.0.0.1:${other.port}/file").build(),
                )
                forum.start()
                HttpClient.get("http://localhost:${forum.port}/forum.php?mod=attachment", sessionHeaders).use {
                    assertEquals(200, it.code)
                    assertEquals("127.0.0.1", it.request.url.host)
                    assertNull("a cookie of another host is not handed back", it.headers["Set-Cookie"])
                }
                val first = requireNotNull(forum.takeRequest(1, TimeUnit.SECONDS))
                assertEquals("s_auth=synthetic", first.headers["Cookie"])
            }
            val hop = requireNotNull(other.takeRequest(1, TimeUnit.SECONDS))
            assertNull(hop.headers["Cookie"])
            assertTrue(hop.headers.names().none { it.startsWith("X-Tsdmapp-", ignoreCase = true) })
            assertEquals("text/html", hop.headers["Accept"])
        }
    }

    @Test fun theSessionStaysOnTheHostAndNeverLeavesHttpsForHttp() {
        fun keeps(origin: String, hop: String) =
            HttpClient.keepsSession(origin.toHttpUrl(), hop.toHttpUrl())

        assertTrue(keeps("https://www.forum.test/forum.php", "https://www.forum.test/next"))
        assertTrue(keeps("http://127.0.0.1/forum.php", "http://127.0.0.1/next"))
        assertTrue(keeps("http://www.forum.test/forum.php", "https://www.forum.test/forum.php"))
        assertFalse(keeps("https://www.forum.test/forum.php", "http://www.forum.test/forum.php"))
        assertFalse(keeps("https://www.forum.test/forum.php", "https://forum.test/forum.php"))
        assertFalse(keeps("https://www.forum.test/forum.php", "https://www.forum.test.example/forum.php"))
        assertFalse(keeps("https://www.forum.test/forum.php", "https://cdn.example/file"))
    }

    // An image is read up to the limit Dart sends with it (`maxBytes`), then given up (KT_HTTP_TOO_LARGE).
    @Test fun aBodySayingItIsOverTheLimitIsNotRead() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse(body = "x".repeat(64 * 1024)))
            server.start()
            val resp = HttpClient.get(server.url("/a.png").toString(), hashMapOf())
            val e = assertThrows(HttpClient.ResponseTooLargeException::class.java) {
                HttpClient.readBody(resp.body, maxBytes = 4096)
            }
            assertEquals("KT_HTTP_TOO_LARGE", HttpClient.errorCode(e))
        }
    }

    @Test fun aBodyTellingNoSizeIsGivenUpOnceOverTheLimit() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse.Builder().chunkedBody("x".repeat(256 * 1024), 1024).build())
            server.start()
            val resp = HttpClient.get(server.url("/a.png").toString(), hashMapOf())
            assertEquals(-1L, resp.body.contentLength())
            var received = 0L
            assertThrows(HttpClient.ResponseTooLargeException::class.java) {
                HttpClient.readBody(resp.body, maxBytes = 4096) { r, _ -> received = r }
            }
            assertTrue("stopped near the limit, not at the end: $received", received <= 4096)
        }
    }

    @Test fun aBodyWithinTheLimitOrWithoutOneIsReadWhole() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse(body = "x".repeat(4096)))
            server.enqueue(MockResponse.Builder().chunkedBody("y".repeat(4096), 1000).build())
            server.enqueue(MockResponse(body = "z".repeat(64 * 1024)))
            server.start()
            val url = server.url("/a.png").toString()
            assertEquals(4096, HttpClient.readBody(HttpClient.get(url, hashMapOf()).body, maxBytes = 4096).size)
            assertEquals(4096, HttpClient.readBody(HttpClient.get(url, hashMapOf()).body, maxBytes = 4096).size)
            assertEquals(64 * 1024, HttpClient.readBody(HttpClient.get(url, hashMapOf()).body).size)
        }
    }

    // A connection kept for reuse that the server has closed meanwhile (Apache closes an idle one after 5s): OkHttp only
    // checks a pooled connection closely before a request with a body, so a GET is written into it and fails with
    // "unexpected end of stream". The ordinary client sends it again on a new connection; a single attempt may not.
    private fun answerThenCloseTheConnection(body: String) =
        MockResponse.Builder().body(body).onResponseEnd(SocketEffect.ShutdownConnection).build()

    private fun waitForTheServerToClose() = Thread.sleep(300)

    @Test fun aSingleAttemptGetIsNeverWrittenIntoAConnectionTheServerClosedWhileIdle() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(answerThenCloseTheConnection("thread page"))
            server.enqueue(MockResponse(body = "vote counted"))
            server.start()
            HttpClient.get(server.url("/thread").toString(), hashMapOf()).use { assertEquals(200, it.code) }
            waitForTheServerToClose()
            HttpClient.get(server.url("/vote?stand=1").toString(), hashMapOf(), singleAttempt = true).use {
                assertEquals("vote counted", it.body.string())
            }
            assertEquals(2, server.requestCount)
        }
    }

    @Test fun aSingleAttemptKeepsNoConnectionForTheNextOne() = runBlocking {
        // Two writes some seconds apart (a vote, then another): the first one's connection is not kept for the second.
        MockWebServer().use { server ->
            server.enqueue(answerThenCloseTheConnection("first vote counted"))
            server.enqueue(MockResponse(body = "second vote counted"))
            server.start()
            HttpClient.get(server.url("/vote?stand=1").toString(), hashMapOf(), singleAttempt = true).use {
                assertEquals("first vote counted", it.body.string())
            }
            waitForTheServerToClose()
            HttpClient.get(server.url("/vote?stand=2").toString(), hashMapOf(), singleAttempt = true).use {
                assertEquals("second vote counted", it.body.string())
            }
            assertEquals(2, server.requestCount)
        }
    }

    @Test fun aReadFollowingNoRedirectIsSentAgainWhenAKeptConnectionTurnsOutClosed() = runBlocking {
        // The audio attachment: requested hop by hop after the thread page, often more than 5 seconds later.
        MockWebServer().use { server ->
            server.enqueue(answerThenCloseTheConnection("thread page"))
            server.enqueue(MockResponse.Builder().code(302).addHeader("Location", "/elsewhere.mp3").build())
            server.enqueue(MockResponse(body = "Must not be requested: the caller follows the redirect itself"))
            server.start()
            HttpClient.get(server.url("/thread").toString(), hashMapOf()).use { assertEquals(200, it.code) }
            waitForTheServerToClose()
            HttpClient.get(server.url("/attachment").toString(), hashMapOf(), followRedirects = false).use {
                assertEquals(302, it.code)
                assertEquals("/elsewhere.mp3", it.header("Location"))
            }
            assertEquals(2, server.requestCount)
        }
    }

    @Test fun aReadFollowingNoRedirectAnswersEveryKindOfRedirectAsItIs() = runBlocking {
        MockWebServer().use { server ->
            for (code in listOf(301, 302, 303, 307, 308)) {
                server.enqueue(MockResponse.Builder().code(code).addHeader("Location", "/next").build())
            }
            server.start()
            for (code in listOf(301, 302, 303, 307, 308)) {
                HttpClient.get(server.url("/attachment").toString(), hashMapOf(), followRedirects = false).use {
                    assertEquals(code, it.code)
                }
            }
            assertEquals(5, server.requestCount)
        }
    }

    // The Dart side signs each request for its own url (`RequestSignTransport`) and follows the redirects itself: a
    // post asked for no redirect answers it as it is, whatever kind, and is still an ordinary one (a 503 that asks
    // for an immediate retry is sent again).
    @Test fun aPostFollowingNoRedirectAnswersEveryKindOfRedirectAsItIs() = runBlocking {
        MockWebServer().use { server ->
            val codes = listOf(301, 302, 303, 307, 308)
            repeat(3) { for (code in codes) server.enqueue(MockResponse.Builder().code(code).addHeader("Location", "/next").build()) }
            server.start()
            val url = server.url("/forum.php?mod=post").toString()
            for (code in codes) {
                HttpClient.postForm(url, hashMapOf(), hashMapOf("field" to "value"), followRedirects = false).use {
                    assertEquals(code, it.code)
                }
            }
            for (code in codes) {
                HttpClient.postMultipart(url, hashMapOf(), hashMapOf("field" to "value"), followRedirects = false).use {
                    assertEquals(code, it.code)
                }
            }
            for (code in codes) {
                HttpClient.postJson(url, hashMapOf(), "{}", followRedirects = false).use { assertEquals(code, it.code) }
            }
            assertEquals(15, server.requestCount)
        }
    }

    @Test fun aPostFollowingNoRedirectKeepsThe503RetryOfAnOrdinaryForm() = runBlocking {
        MockWebServer().use { server ->
            server.enqueue(MockResponse.Builder().code(503).addHeader("Retry-After", "0").build())
            server.enqueue(MockResponse(body = "done"))
            server.start()
            HttpClient.postForm(server.url("/forum.php").toString(), hashMapOf(), hashMapOf("a" to "b"), followRedirects = false).use {
                assertEquals(200, it.code)
            }
            assertEquals(2, server.requestCount)
        }
    }

    @Test fun theProductReadAndASingleAttemptFollowNoRedirectEitherWay() {
        val fetch = "https://forum.example/plugin.php?id=formpost:fetch"
        assertSame(HttpClient.postFormClient(fetch, false), HttpClient.postFormClient(fetch, false, followRedirects = false))
        val form = "https://forum.example/forum.php"
        assertSame(HttpClient.postFormClient(form, true), HttpClient.postFormClient(form, true, followRedirects = false))
        assertNotSame(HttpClient.postFormClient(form, false), HttpClient.postFormClient(form, false, followRedirects = false))
        assertFalse(HttpClient.postFormClient(form, false, followRedirects = false).followRedirects)
        assertTrue(HttpClient.postFormClient(form, false, followRedirects = false).retryOnConnectionFailure)
    }
}
