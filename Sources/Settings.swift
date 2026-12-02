import SwiftUI

struct SettingsView: View {
    @ObservedObject var model: Model
    @State var selection: Meter = .cpu
    let openPanel: (Meter) -> Void
    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 8) {
                ForEach(Meter.allCases) { m in
                    Button { selection = m } label: {
                        Image(systemName:m.icon).font(.system(size: 19)).frame(width:40,height:36)
                            .foregroundStyle(selection == m ? Color.white : Color.primary)
                            .background(selection == m ? Color.accentColor : .clear,in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain).accessibilityLabel(m.title).help(m.title)
                }
                Spacer()
            }.padding(.top, 15).frame(width: 74).background(.quaternary.opacity(0.5))
            VStack(alignment:.leading,spacing: 12) {
                HStack {
                    Image(systemName:selection.icon).foregroundStyle(.blue)
                    Text(selection.title).font(.title2.bold())
                }
                ScrollView {
                    MeterPanel(model:model,meter:selection,select:{ selection = $0 },settings:{ openPanel(selection) })
                        .clipShape(RoundedRectangle(cornerRadius: 13))
                }.scrollIndicators(.hidden)
                Button("打开菜单栏面板") { openPanel(selection) }
            }.padding(16).frame(width: 338)
            Divider()
            ScrollView {
                VStack(alignment:.leading,spacing: 16) {
                    Text("菜单栏").font(.headline)
                    ForEach(model.options.order) { m in
                        HStack {
                            Toggle(m.title,isOn:Binding(get:{ !model.options.hidden.contains(m) },set:{ enabled in
                                if enabled { model.options.hidden.remove(m) } else { model.options.hidden.insert(m) }
                            }))
                            Spacer()
                            Button { move(m,-1) } label: { Image(systemName:"chevron.up") }
                                .disabled(model.options.order.first == m).accessibilityLabel("左移" + m.title)
                            Button { move(m,1) } label: { Image(systemName:"chevron.down") }
                                .disabled(model.options.order.last == m).accessibilityLabel("右移" + m.title)
                        }.buttonStyle(.borderless)
                    }
                    Divider()
                    Picker("更新频率",selection:$model.options.seconds) {
                        ForEach([1,2,5,10],id: \.self) { Text("\($0) 秒").tag($0) }
                    }
                    Picker("温度单位",selection:$model.options.fahrenheit) {
                        Text("摄氏 °C").tag(false); Text("华氏 °F").tag(true)
                    }
                    Picker("传感器顶栏",selection:Binding(get:{ model.options.sensorReadout ?? .cpu },set:{ model.options.sensorReadout = $0 })) {
                        ForEach(SensorDisplay.allCases,id: \.self) { Text($0.title).tag($0) }
                    }
                    Picker("网络速率",selection:$model.options.bits) {
                        Text("字节 / 秒").tag(false); Text("比特 / 秒").tag(true)
                    }
                    Picker("世界时钟",selection:$model.options.zone) {
                        Text("UTC").tag("")
                        ForEach(TimeZone.knownTimeZoneIdentifiers,id: \.self) { Text($0).tag($0) }
                    }
                    Divider()
                    Toggle("CPU 持续超标时在菜单栏提醒",isOn:$model.options.alert)
                    Stepper("阈值   \(model.options.threshold)%",value:$model.options.threshold,in:1...100)
                        .disabled(!model.options.alert)
                    Stepper("持续   \(model.options.hold) 秒",value:$model.options.hold,in:1...120)
                        .disabled(!model.options.alert)
                    Divider()
                    Button("退出系统仪表") { NSApp.terminate(nil) }
                }.padding(18)
            }
        }.frame(width:818,height:628)
    }
    private func move(_ m: Meter,_ offset: Int) {
        guard let i = model.options.order.firstIndex(of:m), model.options.order.indices.contains(i+offset) else { return }
        model.options.order.swapAt(i,i+offset)
    }
}
