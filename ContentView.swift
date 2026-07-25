import SwiftUI

struct ContentView: View {
    var body: some View {
        WebView()
            .ignoresSafeArea(.keyboard) // キーボード表示時のレイアウト崩れ防止
    }
}
