import SwiftUI

struct PropertySection<Content:View>:View{
    let title:String
    @State private var expanded:Bool
    let content:Content
    init(_ title:String,open:Bool=true,@ViewBuilder content:()->Content){
        self.title=title;_expanded=State(initialValue:open);self.content=content()
    }
    var body:some View{
        VStack(alignment:.leading,spacing:0){
            Button{expanded.toggle()}label:{
                HStack(spacing:6){
                    Text(title).font(.system(size:12,weight:.semibold))
                    Rectangle().fill(Color(nsColor:rgb("C6C6C6"))).frame(height:1)
                    Image(systemName:expanded ? "chevron.up":"chevron.down")
                        .font(.system(size:10,weight:.semibold)).foregroundStyle(.secondary)
                }.frame(height:24).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if expanded{
                VStack(alignment:.leading,spacing:5){content}.padding(.horizontal,3).padding(.bottom,4)
            }
        }.font(.system(size:12)).toggleStyle(.checkbox).controlSize(.small)
    }
}
