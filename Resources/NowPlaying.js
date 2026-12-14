// Read the local sessions for the applications currently producing audio.
// A browser may publish under a WebKit helper rather than its own bundle.
ObjC.import('Foundation')
ObjC.bindFunction('getppid', ['int', []])

function run(argv) {
    const parent = Number(argv[0])
    const bundles = argv.slice(1)
    $.NSBundle.bundleWithPath('/System/Library/PrivateFrameworks/MediaRemote.framework').load
    const Controller = $.NSClassFromString('MRNowPlayingController')
    function observe(bundle) {
        const config = Controller.localRouteController.configuration
        if (bundle) {
            const path = $.NSClassFromString('MRPlayerPath').alloc
                .initWithOriginBundleIdentifierPlayer(config.destination.origin, bundle, undefined)
            config.destination = $.NSClassFromString('MRDestination').alloc.initWithPlayerPath(path)
        }
        const request = config.playbackQueueRequest
        request.artworkWidth = 320
        request.artworkHeight = 320
        config.playbackQueueRequest = request
        const controller = Controller.alloc.initWithConfiguration(config)
        controller.beginLoadingUpdates
        return controller
    }

    const local = observe()
    const targets = bundles.map(observe)
    const previous = new Map()
    while ($.getppid() === parent) {
        $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.25))
        const route = local.response
        for (let i = 0; i < bundles.length; ++i) {
            const bundle = bundles[i]
            const direct = targets[i].response
            const response = owner(route) === bundle && hasTitle(route) ? route : direct
            const info = owner(response) === bundle && hasTitle(response) && response.playbackQueue.nowPlayingInfo
            const get = key => info.objectForKey('kMRMediaRemoteNowPlayingInfo' + key)
            const art = info && get('ArtworkData')
            const snapshot = info ? {
                bundle,
                displayName: ObjC.unwrap(response.playerPath.client.displayName),
                title: ObjC.unwrap(get('Title')),
                artist: ObjC.unwrap(get('Artist')),
                album: ObjC.unwrap(get('Album')),
                duration: ObjC.unwrap(get('Duration')),
                elapsedTime: ObjC.unwrap(get('ElapsedTime')),
                timestamp: ObjC.unwrap(get('Timestamp'))?.getTime(),
                playbackRate: ObjC.unwrap(get('PlaybackRate')) ?? (Number(response.playbackState) === 1 ? 1 : 0),
                artworkID: ObjC.unwrap(get('ArtworkIdentifier')),
                artworkSize: Number(art.length) || 0
            } : {bundle}
            const key = JSON.stringify(snapshot)
            if (key === previous.get(bundle)) continue
            previous.set(bundle, key)
            if (snapshot.artworkSize) snapshot.artworkData = ObjC.unwrap(art.base64EncodedStringWithOptions(0))
            const line = $(JSON.stringify(snapshot) + '\n')
            $.NSFileHandle.fileHandleWithStandardOutput.writeData(line.dataUsingEncoding($.NSUTF8StringEncoding))
        }
    }
}

function owner(response) {
    if (response.isNil() || response.playerPath.isNil()) return
    const client = response.playerPath.client
    if (client.isNil()) return
    return ObjC.unwrap(client.parentApplicationBundleIdentifier) || ObjC.unwrap(client.bundleIdentifier)
}

function hasTitle(response) {
    if (response.playbackQueue.isNil()) return false
    const info = response.playbackQueue.nowPlayingInfo
    return !info.isNil() && !!ObjC.unwrap(info.objectForKey('kMRMediaRemoteNowPlayingInfoTitle'))
}
