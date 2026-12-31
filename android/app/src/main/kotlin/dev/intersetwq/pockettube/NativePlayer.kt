package dev.intersetwq.pockettube

import android.content.Context
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.exoplayer.ExoPlayer
import io.flutter.view.TextureRegistry
import java.io.File

/**
 * Owns the single in-app ExoPlayer instance. Video frames render into a
 * Flutter external texture (SurfaceProducer), avoiding platform views so the
 * player works with Flutter's texture layer composition.
 */
class NativePlayerHost(
    private val context: Context,
    private val textureRegistry: TextureRegistry,
) {
    private var player: ExoPlayer? = null
    private var textureProducer: TextureRegistry.SurfaceProducer? = null
    private var videoWidth = 0
    private var videoHeight = 0
    private var errorMessage: String? = null

    private val listener = object : Player.Listener {
        override fun onVideoSizeChanged(videoSize: VideoSize) {
            videoWidth = videoSize.width
            videoHeight = videoSize.height
            if (videoWidth > 0 && videoHeight > 0) {
                textureProducer?.setSize(videoWidth, videoHeight)
            }
        }

        override fun onPlayerError(error: PlaybackException) {
            errorMessage = error.message ?: error.errorCodeName
        }
    }

    fun open(file: File, autoplay: Boolean, video: Boolean): Map<String, Any?> {
        release()
        videoWidth = 0
        videoHeight = 0
        errorMessage = null

        val exo = ExoPlayer.Builder(context).build()
        player = exo
        exo.addListener(listener)
        exo.setAudioAttributes(
            AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                .build(),
            true,
        )
        exo.setHandleAudioBecomingNoisy(true)

        var textureId: Long? = null
        if (video) {
            val producer = textureRegistry.createSurfaceProducer()
            producer.setSize(1280, 720)
            producer.setCallback(object : TextureRegistry.SurfaceProducer.Callback {
                override fun onSurfaceAvailable() {
                    if (player === exo) {
                        exo.setVideoSurface(producer.surface)
                    }
                }

                override fun onSurfaceCleanup() {
                    if (player === exo) {
                        exo.clearVideoSurface()
                    }
                }
            })
            textureProducer = producer
            textureId = producer.id()
            exo.setVideoSurface(producer.surface)
        }

        exo.setMediaItem(MediaItem.fromUri(android.net.Uri.fromFile(file)))
        exo.playWhenReady = autoplay
        exo.prepare()
        return mapOf("textureId" to textureId)
    }

    fun play() {
        val exo = player ?: return
        if (exo.playbackState == Player.STATE_ENDED) {
            exo.seekTo(0)
        }
        exo.playWhenReady = true
    }

    fun pause() {
        player?.playWhenReady = false
    }

    fun seekTo(positionMs: Long) {
        val exo = player ?: return
        var target = positionMs.coerceAtLeast(0)
        val duration = exo.duration
        if (duration != C.TIME_UNSET && duration > 0) {
            target = target.coerceAtMost(duration)
        }
        exo.seekTo(target)
    }

    fun close() {
        release()
        videoWidth = 0
        videoHeight = 0
        errorMessage = null
    }

    fun state(): Map<String, Any?> {
        val exo = player ?: return mapOf("active" to false)
        val duration = exo.duration.let { if (it == C.TIME_UNSET || it < 0) 0L else it }
        return mapOf(
            "active" to true,
            "isPlaying" to exo.isPlaying,
            "playWhenReady" to exo.playWhenReady,
            "buffering" to (exo.playbackState == Player.STATE_BUFFERING),
            "ended" to (exo.playbackState == Player.STATE_ENDED),
            "idle" to (exo.playbackState == Player.STATE_IDLE),
            "positionMs" to exo.currentPosition.coerceAtLeast(0L),
            "durationMs" to duration,
            "bufferedMs" to exo.bufferedPosition.coerceAtLeast(0L),
            "videoWidth" to videoWidth,
            "videoHeight" to videoHeight,
            "error" to errorMessage?.takeIf { it.isNotBlank() },
        )
    }

    private fun release() {
        val exo = player
        if (exo != null) {
            player = null
            exo.removeListener(listener)
            exo.clearVideoSurface()
            exo.release()
        }
        textureProducer?.release()
        textureProducer = null
    }
}
