// SPDX-License-Identifier: AGPL-3.0-only
// The worker thread of Main.qml's readSlow(): reads one file per message
// {id, path} and answers {id, text}, with "" where it could not be read.
// A read here may wait on hardware (the battery's gauge, a light sensor
// waking up) without the slideshow's thread waiting with it.
WorkerScript.onMessage = function(message) {
    const request = new XMLHttpRequest()
    request.onreadystatechange = function() {
        if (request.readyState === XMLHttpRequest.DONE)
            WorkerScript.sendMessage({ id: message.id, text: request.responseText || "" })
    }
    request.open("GET", "file://" + message.path)
    request.send()
}
