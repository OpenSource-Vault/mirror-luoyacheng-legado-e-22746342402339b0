// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import VisionKit
import Vision
import AVFoundation

@MainActor struct LiveSourceScanner:View{
    let onCode:(String)->Void
    @Environment(\.dismiss) private var dismiss
    @State private var authorized=false
    @State private var message=""
    @State private var delivered=false
    var body:some View{
        NavigationStack{
            Group{
                if authorized{
                    QRScannerSurface{code in
                        guard !delivered else{return}
                        delivered=true;onCode(code)
                    } onError:{message="无法启动摄像头扫描";authorized=false}
                }else{ContentUnavailableView("扫码",systemImage:"qrcode.viewfinder",description:Text(message.isEmpty ? "正在检查相机权限":message))}
            }.navigationTitle("扫描书源二维码").readerThemedNavigation()
                .toolbar{ToolbarItem(placement:.cancellationAction){Button("关闭"){dismiss()}}}
                .task{
                    guard DataScannerViewController.isSupported else{message="此设备不支持实时扫描，请使用相册导入";return}
                    switch AVCaptureDevice.authorizationStatus(for:.video){
                    case .authorized:authorized=true
                    case .notDetermined:authorized=await AVCaptureDevice.requestAccess(for:.video)
                    default:authorized=false
                    }
                    if !authorized{message="未获得相机权限，请使用相册或在系统设置开启权限"}
                    else if !DataScannerViewController.isAvailable{authorized=false;message="摄像头当前不可用，请使用相册"}
                }
        }
    }
}
@MainActor private struct QRScannerSurface:UIViewControllerRepresentable{
    let onCode:(String)->Void
    let onError:()->Void
    func makeCoordinator()->Coordinator{Coordinator(onCode:onCode,onError:onError)}
    func makeUIViewController(context:Context)->DataScannerViewController{
        let scanner=DataScannerViewController(recognizedDataTypes:[.barcode(symbologies:[.qr])],qualityLevel:.balanced,recognizesMultipleItems:false,isHighFrameRateTrackingEnabled:false,isHighlightingEnabled:true)
        scanner.delegate=context.coordinator
        Task{@MainActor in
            guard !context.coordinator.stopped else{return}
            do{try scanner.startScanning()}catch{context.coordinator.onError()}
        }
        return scanner
    }
    func updateUIViewController(_ uiViewController:DataScannerViewController,context:Context){}
    static func dismantleUIViewController(_ uiViewController:DataScannerViewController,coordinator:Coordinator){coordinator.stopped=true;uiViewController.stopScanning();uiViewController.delegate=nil}
    @MainActor final class Coordinator:NSObject,DataScannerViewControllerDelegate{
        let onCode:(String)->Void
        let onError:()->Void
        var stopped=false
        init(onCode:@escaping(String)->Void,onError:@escaping()->Void){self.onCode=onCode;self.onError=onError}
        func dataScanner(_ dataScanner:DataScannerViewController,didTapOn item:RecognizedItem){
            guard !stopped,case .barcode(let barcode)=item,let text=barcode.payloadStringValue,!text.isEmpty,text.utf8.count<=1024*1024 else{return}
            stopped=true;dataScanner.stopScanning();onCode(text)
        }
        func dataScanner(_ dataScanner:DataScannerViewController,becameUnavailableWithError error:DataScannerViewController.ScanningUnavailable){stopped=true;onError()}
    }
}
