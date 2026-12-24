import AVFoundation
import MediaPlayer
import SwiftUI

struct Segment:Equatable {
    var text:String
    var offset:Int
    static func split(_ text:String,from start:Int,limit:Int)->[Segment] {
        var position=0,begin=0,buffer=""
        var result=[Segment]()
        for c in text {
            if position>=start {
                if buffer.isEmpty {begin=position}
                buffer.append(c)
                if "。！？!?\n".contains(c) || buffer.count>=limit {
                    if !buffer.trimmed.isEmpty {result.append(Segment(text:buffer.trimmed,offset:begin))}
                    buffer=""
                }
            }
            position+=c.utf16.count
        }
        if !buffer.trimmed.isEmpty {result.append(Segment(text:buffer.trimmed,offset:begin))}
        return result
    }
}

@MainActor protocol TTSProvider:AnyObject {
    func play(_ index:Int,segments:[Segment],done:@escaping (Result<Void,Error>)->Void)
    func pause()
    func resume()
    func stop()
}
@MainActor final class DeviceVoice:NSObject,TTSProvider,AVSpeechSynthesizerDelegate {
    private let synth=AVSpeechSynthesizer()
    private let speed:Double
    private var completion:((Result<Void,Error>)->Void)?
    private var current:AVSpeechUtterance?
    init(speed:Double) {self.speed=speed;super.init();synth.delegate=self}
    func play(_ index:Int,segments:[Segment],done:@escaping (Result<Void,Error>)->Void) {
        let speech=AVSpeechUtterance(string:segments[index].text)
        speech.voice=AVSpeechSynthesisVoice(language:"zh-CN")
        speech.rate=min(AVSpeechUtteranceMaximumSpeechRate,AVSpeechUtteranceDefaultSpeechRate*Float(speed))
        completion=done;current=speech;synth.speak(speech)
    }
    nonisolated func speechSynthesizer(_ synthesizer:AVSpeechSynthesizer,didFinish utterance:AVSpeechUtterance) {
        Task { @MainActor in if self.current===utterance {self.completion?(.success(()))} }
    }
    func pause(){synth.pauseSpeaking(at:.immediate)}
    func resume(){synth.continueSpeaking()}
    func stop(){current=nil;completion=nil;synth.stopSpeaking(at:.immediate)}
}

@MainActor final class OnlineVoice:NSObject,TTSProvider,AVAudioPlayerDelegate {
    let config:VoiceConfig,speed:Double,key:String,client:NetworkClient
    private var player:AVAudioPlayer?
    private var paused=false
    private var queue=[Int:Task<Data,Error>]()
    private var playing:Task<Void,Never>?
    private var completion:((Result<Void,Error>)->Void)?
    init(_ config:VoiceConfig,speed:Double,key:String,client:NetworkClient) {
        self.config=config;self.speed=speed;self.key=key;self.client=client
    }
    private func enqueue(_ idx:Int,segments:[Segment]) {
        guard segments.indices.contains(idx),queue[idx]==nil else {return}
        let text=segments[idx].text
        queue[idx]=Task { [config,speed,key,client] in
            try await config.audio(text,speed:speed,key:key,client:client)
        }
    }
    func play(_ index:Int,segments:[Segment],done:@escaping (Result<Void,Error>)->Void) {
        playing?.cancel()
        completion=done
        enqueue(index,segments:segments)
        playing=Task {
            do {
                guard let task=queue[index] else {return}
                let data=try await task.value
                queue[index]=nil
                try Task.checkCancellation()
                let audio:AVAudioPlayer
                if let direct=try? AVAudioPlayer(data:data) {
                    audio=direct
                } else {
                    audio=try AVAudioPlayer(data:data,fileTypeHint:AVFileType.mp3.rawValue)
                }
                audio.delegate=self;player=audio
                if !paused && !audio.play() {throw Problem("此音频格式无法播放")}
                let prefetchEnd=min(segments.count,index+config.concurrency)
                if index+1<prefetchEnd {
                    for n in (index+1)..<prefetchEnd {enqueue(n,segments:segments)}
                }
            } catch { if !Task.isCancelled {done(.failure(error))} }
        }
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player:AVAudioPlayer,successfully flag:Bool) {
        Task { @MainActor in
            if self.player===player {self.completion?(flag ? .success(()):.failure(Problem("音频播放中断")))}
        }
    }
    nonisolated func audioPlayerDecodeErrorDidOccur(_ player:AVAudioPlayer,error:Error?) {
        Task { @MainActor in self.completion?(.failure(error ?? Problem("音频解码失败"))) }
    }
    func pause(){paused=true;player?.pause()}
    func resume(){paused=false;player?.play()}
    func stop(){
        playing?.cancel();queue.values.forEach{$0.cancel()};queue.removeAll()
        player?.stop();player=nil;completion=nil
    }
}
@MainActor final class Narration:ObservableObject {
    @Published var active=false; @Published var paused=false
    @Published var segment:Segment?
    @Published var error:String?
    @Published var status=""
    var skip:((Int)->Void)?
    var onEnd:(()->Void)?
    private var provider:TTSProvider?
    private var sleepTask:Task<Void,Never>?
    private var items=[Segment]()
    private var index=0
    private var commands=[(MPRemoteCommand,Any)]()
    private var sessionID=UUID()
    private var title=""
    init() {
        let center=MPRemoteCommandCenter.shared()
        func bind(_ command:MPRemoteCommand,_ action:@escaping @MainActor (Narration)->Void) {
            let token=command.addTarget { [weak self] _ in
                Task {@MainActor in if let self {action(self)} }
                return .success
            }
            commands.append((command,token))
        }
        bind(center.pauseCommand){$0.pause()};bind(center.playCommand){$0.resume()}
        bind(center.togglePlayPauseCommand){$0.toggle()}
        bind(center.nextTrackCommand){$0.skip?(1)};bind(center.previousTrackCommand){$0.skip?(-1)}
        bind(center.stopCommand){$0.stop()}
        NotificationCenter.default.addObserver(self,selector:#selector(interrupted(_:)),name:AVAudioSession.interruptionNotification,object:nil)
        NotificationCenter.default.addObserver(self,selector:#selector(routeChange(_:)),name:AVAudioSession.routeChangeNotification,object:nil)
    }
    deinit {for (command,token) in commands {command.removeTarget(token)};NotificationCenter.default.removeObserver(self)}
    @objc private func interrupted(_ note:Notification) {
        if note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue {pause()}
    }
    @objc private func routeChange(_ note:Notification) {
        if note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {pause()}
    }
    func start(_ text:String,title:String,from offset:Int=0,config:VoiceConfig?,speed:Double,key:String?=nil,minutes:Int=0,continuing:Bool=false) {
        provider?.stop();sessionID=UUID()
        if !continuing {sleepTask?.cancel()}
        do {
            let audio=AVAudioSession.sharedInstance()
            try audio.setCategory(.playback,mode:.spokenAudio)
            try audio.setActive(true)
            self.title=title;error=nil;status=""
            items=Segment.split(text,from:offset,limit:config?.length ?? 150)
            guard !items.isEmpty else {throw Problem("没有可朗读的文字")}
            if let config {
                let client=NetworkClient(log:{[weak self] value in Task {@MainActor in self?.status=value}})
                provider=OnlineVoice(config,speed:speed,key:key ?? Vault.read(config.account),client:client)
            } else {provider=DeviceVoice(speed:speed)}
            if !continuing && minutes>0 {
                sleepTask=Task { [weak self] in
                    try? await Task.sleep(for:.seconds(minutes*60))
                    if !Task.isCancelled {self?.stop()}
                }
            }
            index=0;active=true;paused=false;advance()
        } catch {self.error=error.localizedDescription;stop()}
    }
    private func advance() {
        guard active else {return}
        guard index<items.count else {
            if let onEnd {onEnd()} else {stop()}
            return
        }
        segment=items[index];publish()
        let id=sessionID
        provider?.play(index,segments:items) { [weak self] result in
            guard let self,self.sessionID==id else{return}
            switch result {
            case .success:self.index+=1;self.advance()
            case .failure(let e):self.error=e.localizedDescription;self.stop()
            }
        }
    }
    private func publish() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo=[MPMediaItemPropertyTitle:title,MPMediaItemPropertyArtist:"阅读",MPNowPlayingInfoPropertyPlaybackRate:paused ? 0.0:1.0]
    }
    func pause(){guard active else{return};paused=true;provider?.pause();publish()}
    func resume(){guard active else{return};paused=false;provider?.resume();publish()}
    func toggle(){paused ? resume():pause()}
    func stop(){
        sessionID=UUID();sleepTask?.cancel();provider?.stop();provider=nil;active=false;paused=false;segment=nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo=nil
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
    }
}

