package kzs.th000.tsdm_client

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.ConnectionPool
import okhttp3.FormBody
import okhttp3.Headers
import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.Interceptor
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.MediaType.Companion.toMediaTypeOrNull
import okhttp3.MultipartBody
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.asRequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import okhttp3.ResponseBody
import okio.BufferedSink
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.net.ConnectException
import java.net.NoRouteToHostException
import java.net.ProxySelector
import java.net.SocketTimeoutException
import java.net.UnknownHostException
import java.util.concurrent.TimeUnit

object HttpClient {
    // The forum answers quickly, so its requests keep the OkHttp defaults (10s): a page under a weak network must fail
    // as fast as it always did. Every client below is built from this one and keeps its network interceptor.
    private val client by lazy {
        OkHttpClient.Builder()
            .proxySelector(ProxySelector.getDefault())
            .addNetworkInterceptor(sessionScope)
            .build()
    }

    // The Dart side puts the forum's cookie and the app's `X-Tsdmapp-*` headers in the request as plain headers, and
    // reads the `Set-Cookie` of the answer as one of the url it asked for. OkHttp follows a redirect with every header
    // but `Authorization`: these would go on to whatever host the redirect names. They only go to the host of the url
    // asked for, and not over http when that url was https ([keepsSession]); a hop anywhere else goes without them, and
    // its `Set-Cookie` is not handed back. No host is named here: a build pointed at a test forum works the same.
    private val sessionScope = Interceptor { chain ->
        val request = chain.request()
        if (keepsSession(chain.call().request().url, request.url)) {
            return@Interceptor chain.proceed(request)
        }
        val stripped = request.newBuilder().apply {
            request.headers.names()
                .filter { it.equals("Cookie", ignoreCase = true) || it.startsWith("X-Tsdmapp-", ignoreCase = true) }
                .forEach { removeHeader(it) }
        }.build()
        chain.proceed(stripped).newBuilder().removeHeader("Set-Cookie").build()
    }

    // Whether a hop to [hop] of a call asked for [origin] may carry the session headers the caller set: the same host,
    // and not https turned into http.
    internal fun keepsSession(origin: HttpUrl, hop: HttpUrl): Boolean =
        origin.host.equals(hop.host, ignoreCase = true) && (hop.isHttps || !origin.isHttps)

    // The plugin api and the image cdn answer slowly under load (the 10s defaults timed out the pokemon heal and the
    // sprite downloads on slower devices), so the requests that go there get more time.
    private val relaxedClient by lazy {
        client.newBuilder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(30, TimeUnit.SECONDS)
            .writeTimeout(60, TimeUnit.SECONDS)
            .build()
    }

    // Never replay a non-idempotent transaction. Its own pool, keeping no connection idle: a request sent once must not
    // be written into a kept connection the server has closed meanwhile (Apache closes an idle one after 5 seconds).
    // OkHttp checks a kept connection closely only before a request with a body, so a GET would be lost there ("unexpected
    // end of stream") with no second attempt to make up for it; a new connection costs a handshake, once per write.
    private val freshConnections by lazy { ConnectionPool(0, 1, TimeUnit.SECONDS) }
    private val singleAttemptClient by lazy { noReplay(client) }
    private val relaxedSingleAttemptClient by lazy { noReplay(relaxedClient) }

    // A single attempt is a write, and its answer is the only way to know whether the server took it: waited for as long
    // as the app waits on the other platforms (60 s, `buildDefaultDio`), not the 10 s after which a page read gives up.
    // Giving up sooner leaves the member not knowing, and sending again posts twice. The connect keeps its timeout: a
    // write that never left is told as fast as before.
    private const val WRITE_ANSWER_TIMEOUT_MILLIS = 60_000L

    private fun noReplay(base: OkHttpClient) = noRedirect(base).newBuilder()
        .retryOnConnectionFailure(false)
        .connectionPool(freshConnections)
        .readTimeout(maxOf(base.readTimeoutMillis.toLong(), WRITE_ANSWER_TIMEOUT_MILLIS), TimeUnit.MILLISECONDS)
        .build()

    // The product read of the forms plugin (`plugin.php?id=formpost:fetch`) answers only once it is done: up to 50 s of
    // reads of the store's pages, then the cover, all within the 90 s the plugin gives itself; its own page waits 75 s
    // for it. The 10 s of [client] gave up on every read of a slow store. Sent once, as every write of the plugin is.
    private val formPostReadClient by lazy {
        noReplay(
            client.newBuilder()
                .connectTimeout(15, TimeUnit.SECONDS)
                .readTimeout(95, TimeUnit.SECONDS)
                .writeTimeout(60, TimeUnit.SECONDS)
                .build(),
        )
    }

    // Whether [url] is the product read of the forms plugin.
    internal fun isFormPostRead(url: String): Boolean = url.toHttpUrlOrNull()?.queryParameter("id") == "formpost:fetch"

    // The editor of the Bangumi index plugin (`plugin.php?id=bgmindex:mod&op=...`) fetches what it lacks from Bangumi
    // before it answers: up to 15 s a call, one or more per thread of a batch, within the 120 s the plugin gives itself
    // (`set_time_limit(120)`); its own page waits without a limit. After 60 s a write it then carries out would be told
    // as of unknown outcome. Sent once, as every op of the plugin is.
    private val bgmIndexModClient by lazy {
        noReplay(
            client.newBuilder()
                .connectTimeout(15, TimeUnit.SECONDS)
                .readTimeout(125, TimeUnit.SECONDS)
                .writeTimeout(60, TimeUnit.SECONDS)
                .build(),
        )
    }

    // Whether [url] is an op of the editor of the Bangumi index plugin, or of its sibling the music index plugin
    // (`plugin.php?id=bgmmusic:mod&op=...`), which fetches from Bangumi, MusicBrainz and the stores before it answers
    // under the same 120 s (`set_time_limit(120)` of its mod.inc.php).
    internal fun isBgmIndexMod(url: String): Boolean =
        url.toHttpUrlOrNull()?.queryParameter("id").let { it == "bgmindex:mod" || it == "bgmmusic:mod" }

    // The client of a form post to [url]: the product read of the forms plugin and the editors of the Bangumi index
    // and music index plugins wait longer, and like a single attempt are never sent twice; a single attempt is never
    // replayed.
    internal fun postFormClient(url: String, singleAttempt: Boolean): OkHttpClient = when {
        isFormPostRead(url) -> formPostReadClient
        isBgmIndexMod(url) -> bgmIndexModClient
        singleAttempt -> singleAttemptClient
        else -> client
    }

    // A read that answers a redirect as it is, for the caller to follow hop by hop (an audio attachment): it shares the
    // connections and, unlike a single attempt, is sent again on a new one when a kept connection turns out closed.
    private val noRedirectClient by lazy { noRedirect(client) }
    private val relaxedNoRedirectClient by lazy { noRedirect(relaxedClient) }

    private fun noRedirect(base: OkHttpClient) = base.newBuilder()
        .followRedirects(false)
        .followSslRedirects(false)
        .build()

    private fun pick(relaxed: Boolean, singleAttempt: Boolean, followRedirects: Boolean = true) = when {
        relaxed && singleAttempt -> relaxedSingleAttemptClient
        singleAttempt -> singleAttemptClient
        relaxed && !followRedirects -> relaxedNoRedirectClient
        !followRedirects -> noRedirectClient
        relaxed -> relaxedClient
        else -> client
    }

    // The plugin's own pages and api answer slowly, and so does the image cdn: those requests get the wider timeouts.
    // The url matters most: the read that fetches the session formhash carries no plugin header yet, and a request made
    // without one (a formhash that could not be read) has to keep the wider timeouts too.
    private fun needsMoreTime(url: String, headers: Map<String, String>): Boolean {
        if (url.contains("id=pokemon")) return true
        val wantsImage = headers.entries.any { (key, value) ->
            key.equals("Accept", ignoreCase = true) && value.startsWith("image/")
        }
        return wantsImage || headers.keys.any { it.equals("X-Pm-Formhash", ignoreCase = true) }
    }

    // A body larger than the caller takes (an image over its limit, `maxBytes` of the Dart side): given up, the rest of
    // it not read. Reported to Dart as "KT_HTTP_TOO_LARGE" ([errorCode]).
    class ResponseTooLargeException(val maxBytes: Long) : IOException("response larger than $maxBytes bytes")

    // The bytes of [body], closed after. With [maxBytes] a body saying it is larger (Content-Length) is not read, and one
    // telling no size is read until it goes over, then given up: [ResponseTooLargeException] either way. [onChunk] is
    // told how much arrived after each piece, with the size told (-1 when none).
    fun readBody(body: ResponseBody, maxBytes: Long? = null, onChunk: ((received: Long, total: Long) -> Unit)? = null): ByteArray =
        body.use {
            val total = body.contentLength()
            if (maxBytes != null && total > maxBytes) throw ResponseTooLargeException(maxBytes)
            if (maxBytes == null && onChunk == null) return@use body.bytes()
            val out = ByteArrayOutputStream(if (total in 1..PREALLOCATED_BODY_MAX) total.toInt() else 256 * 1024)
            val buffer = ByteArray(16 * 1024)
            var received = 0L
            body.byteStream().use { input ->
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    received += count
                    if (maxBytes != null && received > maxBytes) throw ResponseTooLargeException(maxBytes)
                    out.write(buffer, 0, count)
                    onChunk?.invoke(received, total)
                }
            }
            out.toByteArray()
        }

    // Largest buffer allocated up front for a body read in pieces; a larger body grows it as it comes.
    private const val PREALLOCATED_BODY_MAX = 8L * 1024 * 1024

    // Error code of a failed request for the Dart side: "KT_HTTP_UNREACHABLE" when the host was not reached at all (no
    // network, the name not resolved, the connection refused or timed out while connecting), so the app can read a
    // saved copy of a thread page instead; "KT_HTTP_ERROR" for every other failure, a socket that fails after the
    // connect included (the forum was reached).
    fun errorCode(e: Exception): String {
        if (e is ResponseTooLargeException) return "KT_HTTP_TOO_LARGE"
        val unreachable = e is UnknownHostException ||
            e is ConnectException ||
            e is NoRouteToHostException ||
            // Android's socket says so when the connect timed out; a read timeout is "timeout" or "Read timed out".
            (e is SocketTimeoutException && e.message?.startsWith("failed to connect") == true)
        return if (unreachable) "KT_HTTP_UNREACHABLE" else "KT_HTTP_ERROR"
    }

    // A GET that writes (the forum's AJAX menus, a debate vote) is never replayed either: singleAttempt. A read that
    // follows no redirect (followRedirects false) answers the redirect as it is, and is sent again when a kept
    // connection was found closed, as any read is.
    suspend fun get(
        url: String,
        headers: HashMap<String, String>,
        singleAttempt: Boolean = false,
        followRedirects: Boolean = true,
    ): Response {
        val request = Request.Builder()
            .url(url)
            .headers(Headers.headersOf(*headers.toList().flatMap { listOf(it.first, it.second) }.toTypedArray()))
            .get()
            .build()

        return withContext(Dispatchers.IO) {
            try {
                pick(needsMoreTime(url, headers), singleAttempt, followRedirects).newCall(request).execute()
            } catch (e: Exception) {
                throw e
            }
        }
    }

    suspend fun postForm(
        url: String,
        headers: HashMap<String, String>,
        body: HashMap<String, String>,
        singleAttempt: Boolean = false,
    ): Response {
        val formBody = FormBody.Builder().apply {
            body.forEach { (key, value) -> add(key, value) }
        }.build()

        // retryOnConnectionFailure(false) alone does not prevent retries on all
        // responses (for example 503 + Retry-After: 0). OkHttp checks isOneShot
        // before following any response that would resend this body.
        val requestBody = if (singleAttempt) object : RequestBody() {
            override fun contentType() = formBody.contentType()
            override fun contentLength() = formBody.contentLength()
            override fun isOneShot() = true
            override fun writeTo(sink: BufferedSink) = formBody.writeTo(sink)
        } else formBody

        val request = Request.Builder()
            .url(url)
            .headers(Headers.headersOf(*headers.toList().flatMap { listOf(it.first, it.second) }.toTypedArray()))
            .post(requestBody)
            .build()

        return withContext(Dispatchers.IO) {
            try {
                postFormClient(url, singleAttempt).newCall(request).execute()
            } catch (e: Exception) {
                throw e
            }
        }
    }

    /**
     * A value of [body] is a string part, or a map `{"path", "filename", "contentType"}` naming a file to send as the
     * part (the file of a shared image uploaded as an attachment); any other value is sent as its string form.
     *
     * [singleAttempt] as in [postForm]: an upload the server may already have taken is never sent twice.
     */
    suspend fun postMultipart(
        url: String,
        headers: Map<String, String> = emptyMap(),
        body: Map<String, Any?> = emptyMap(),
        singleAttempt: Boolean = false,
    ): Response {
        val multipartBody = MultipartBody.Builder()
            .setType(MultipartBody.FORM)
            .apply {
                body.forEach { (key, value) ->
                    when (value) {
                        is Map<*, *> -> {
                            val path = value["path"] as? String ?: throw IllegalArgumentException("file part without path")
                            val file = File(path)
                            val filename = value["filename"] as? String ?: file.name
                            val type = (value["contentType"] as? String)?.toMediaTypeOrNull()
                            addFormDataPart(key, filename, file.asRequestBody(type))
                        }
                        null -> addFormDataPart(key, "")
                        else -> addFormDataPart(key, value.toString())
                    }
                }
            }
            .build()
        val requestBody = if (singleAttempt) object : RequestBody() {
            override fun contentType() = multipartBody.contentType()
            override fun contentLength() = multipartBody.contentLength()
            override fun isOneShot() = true
            override fun writeTo(sink: BufferedSink) = multipartBody.writeTo(sink)
        } else multipartBody

        val request = Request.Builder()
            .url(url)
            .headers(Headers.headersOf(*headers.toList().flatMap { listOf(it.first, it.second) }.toTypedArray()))
            .post(requestBody)
            .build()

        return withContext(Dispatchers.IO) {
            try {
                (if (singleAttempt) singleAttemptClient else client).newCall(request).execute()
            } catch (e: Exception) {
                throw e
            }
        }
    }

    suspend fun postJson(
        url: String,
        headers: HashMap<String, String>,
        body: String,
        singleAttempt: Boolean = false,
    ): Response {
        val jsonBody = body.toRequestBody("application/json; charset=utf-8".toMediaType())

        // Same reason as postForm: a write the server may already have carried out must not be sent a second time, so a
        // one-shot body (OkHttp checks isOneShot before resending) goes out on the client that does not retry.
        val requestBody = if (singleAttempt) object : RequestBody() {
            override fun contentType() = jsonBody.contentType()
            override fun contentLength() = jsonBody.contentLength()
            override fun isOneShot() = true
            override fun writeTo(sink: BufferedSink) = jsonBody.writeTo(sink)
        } else jsonBody

        val request = Request.Builder()
            .url(url)
            .headers(Headers.headersOf(*headers.toList().flatMap { listOf(it.first, it.second) }.toTypedArray()))
            .post(requestBody)
            .build()

        return withContext(Dispatchers.IO) {
            try {
                pick(needsMoreTime(url, headers), singleAttempt).newCall(request).execute()
            } catch (e: Exception) {
                throw e
            }
        }
    }
}

fun buildResponse(
    statusCode: Int,
    headers: HashMap<String, List<String>>,
    body: ByteArray,
    isRedirect: Boolean,
) : HashMap<String, Any>{
    return hashMapOf(
        Pair("statusCode", statusCode),
        Pair("headers", headers),
        Pair("body", body),
        Pair("isRedirect", isRedirect),
    )
}
