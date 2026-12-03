#ifndef RUNNER_AI_MEDIA_H_
#define RUNNER_AI_MEDIA_H_

#include <memory>

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>

// Backs the `kapynotes/ai_media` channel: what Kapy AI reads of a note's
// video (lib/ai/media_native.dart).
//
// Stills come from Media Foundation's source reader, which decodes, converts
// and scales each frame to the size asked for, and WIC, which turns it the way
// the video plays and writes it as a JPEG. The sound is the AAC track copied
// as it is into an `.m4a` through the sink writer, or encoded to AAC when the
// track is something else. Windows has no PDF text reader in the box, so
// `pdfText` is not implemented and Dart takes that as no text.
//
// The returned channel must be kept alive for as long as the engine is.
std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
RegisterAiMediaChannel(flutter::BinaryMessenger* messenger);

#endif  // RUNNER_AI_MEDIA_H_
