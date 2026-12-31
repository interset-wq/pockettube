package dev.intersetwq.pockettube

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import java.io.File
import java.nio.ByteBuffer

/**
 * Remuxes a video-only track and an audio-only track into one MP4 without
 * re-encoding. Bilibili DASH downloads are fragmented MP4 files, which Android
 * MediaExtractor reads directly on the tested API 24+ devices.
 */
object MediaMerger {
    private val videoProbeMimes = listOf(
        "video/avc",
        "video/hevc",
        "video/av01",
        "video/vp9",
    )
    @Volatile
    private var cachedVideoMimes: List<String>? = null

    fun supportedVideoMimes(cacheDir: File): List<String> {
        cachedVideoMimes?.let { return it }
        synchronized(this) {
            cachedVideoMimes?.let { return it }
            val supported = videoProbeMimes.filter { canMuxVideo(cacheDir, it) }
            cachedVideoMimes = supported
            return supported
        }
    }

    private fun canMuxVideo(cacheDir: File, mime: String): Boolean {
        val probe = File(cacheDir, "mux-probe-${mime.replace('/', '-')}.mp4")
        var muxer: MediaMuxer? = null
        return try {
            if (probe.exists()) probe.delete()
            muxer = MediaMuxer(probe.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            muxer.addTrack(MediaFormat.createVideoFormat(mime, 640, 360))
            true
        } catch (_: Throwable) {
            false
        } finally {
            if (muxer != null) {
                try {
                    muxer.release()
                } catch (_: Exception) {
                    // Probe muxer may not have started.
                }
            }
            probe.delete()
        }
    }

    fun merge(videoFile: File, audioFile: File, outputFile: File) {
        val videoExtractor = MediaExtractor()
        val audioExtractor = MediaExtractor()
        var muxer: MediaMuxer? = null
        try {
            videoExtractor.setDataSource(videoFile.absolutePath)
            audioExtractor.setDataSource(audioFile.absolutePath)
            val videoTrack = findTrack(videoExtractor, "video/")
                ?: throw IllegalArgumentException("Video file has no video track")
            val audioTrack = findTrack(audioExtractor, "audio/")
                ?: throw IllegalArgumentException("Audio file has no audio track")
            val videoFormat = videoExtractor.getTrackFormat(videoTrack)
            val audioFormat = audioExtractor.getTrackFormat(audioTrack)
            val videoMime = videoFormat.getString(MediaFormat.KEY_MIME) ?: "unknown"
            val audioMime = audioFormat.getString(MediaFormat.KEY_MIME) ?: "unknown"
            videoExtractor.selectTrack(videoTrack)
            audioExtractor.selectTrack(audioTrack)

            outputFile.parentFile?.mkdirs()
            if (outputFile.exists()) outputFile.delete()
            val newMuxer = MediaMuxer(
                outputFile.absolutePath,
                MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4,
            )
            muxer = newMuxer
            val outVideo = try {
                newMuxer.addTrack(videoFormat)
            } catch (error: RuntimeException) {
                throw IllegalArgumentException(
                    "$videoMime video is not supported by this device's MP4 muxer; " +
                        "choose an H.264 or H.265 format",
                    error,
                )
            }
            val outAudio = try {
                newMuxer.addTrack(audioFormat)
            } catch (error: RuntimeException) {
                throw IllegalArgumentException(
                    "$audioMime audio is not supported by this device's MP4 muxer",
                    error,
                )
            }
            newMuxer.start()

            val videoBuffer = ByteBuffer.allocateDirect(bufferSize(videoFormat))
            val audioBuffer = ByteBuffer.allocateDirect(bufferSize(audioFormat))
            val info = MediaCodec.BufferInfo()
            var videoSize = videoExtractor.readSampleData(videoBuffer, 0)
            var audioSize = audioExtractor.readSampleData(audioBuffer, 0)
            var videoTime = if (videoSize >= 0) videoExtractor.sampleTime else Long.MAX_VALUE
            var audioTime = if (audioSize >= 0) audioExtractor.sampleTime else Long.MAX_VALUE

            while (videoSize >= 0 || audioSize >= 0) {
                val useVideo = audioSize < 0 || (videoSize >= 0 && videoTime <= audioTime)
                if (useVideo) {
                    writeSample(
                        newMuxer,
                        outVideo,
                        videoBuffer,
                        videoSize,
                        videoTime,
                        videoExtractor.sampleFlags,
                        info,
                    )
                    videoBuffer.clear()
                    if (videoExtractor.advance()) {
                        videoSize = videoExtractor.readSampleData(videoBuffer, 0)
                        videoTime = if (videoSize >= 0) videoExtractor.sampleTime else Long.MAX_VALUE
                    } else {
                        videoSize = -1
                        videoTime = Long.MAX_VALUE
                    }
                } else {
                    writeSample(
                        newMuxer,
                        outAudio,
                        audioBuffer,
                        audioSize,
                        audioTime,
                        audioExtractor.sampleFlags,
                        info,
                    )
                    audioBuffer.clear()
                    if (audioExtractor.advance()) {
                        audioSize = audioExtractor.readSampleData(audioBuffer, 0)
                        audioTime = if (audioSize >= 0) audioExtractor.sampleTime else Long.MAX_VALUE
                    } else {
                        audioSize = -1
                        audioTime = Long.MAX_VALUE
                    }
                }
            }
            newMuxer.stop()
            if (!outputFile.isFile || outputFile.length() <= 0L) {
                throw IllegalStateException("Merged output was not created")
            }
        } finally {
            if (muxer != null) {
                try {
                    muxer.release()
                } catch (_: Exception) {
                    // The muxer may not have started if track setup failed.
                }
            }
            videoExtractor.release()
            audioExtractor.release()
        }
    }

    private fun findTrack(extractor: MediaExtractor, mimePrefix: String): Int? {
        for (index in 0 until extractor.trackCount) {
            val mime = extractor.getTrackFormat(index).getString(MediaFormat.KEY_MIME)
            if (mime != null && mime.startsWith(mimePrefix)) return index
        }
        return null
    }

    private fun bufferSize(format: MediaFormat): Int {
        var size = 1024 * 1024
        try {
            if (format.containsKey(MediaFormat.KEY_MAX_INPUT_SIZE)) {
                size = maxOf(size, format.getInteger(MediaFormat.KEY_MAX_INPUT_SIZE))
            }
        } catch (_: Exception) {
            // Fall back to the default direct buffer size.
        }
        return size.coerceAtMost(32 * 1024 * 1024)
    }

    private fun writeSample(
        muxer: MediaMuxer,
        track: Int,
        buffer: ByteBuffer,
        size: Int,
        timeUs: Long,
        sampleFlags: Int,
        info: MediaCodec.BufferInfo,
    ) {
        val flags = if (sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) {
            MediaCodec.BUFFER_FLAG_KEY_FRAME
        } else {
            0
        }
        info.set(0, size, timeUs, flags)
        muxer.writeSampleData(track, buffer, info)
    }
}
