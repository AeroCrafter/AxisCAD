import Foundation

// A small arithmetic language only. No expression ever goes to a runtime,
// a shell, a script engine, or a key-value lookup on a model object.
struct EquationValue:Equatable {
    var number:Double
    var length=0
    var angle=0
    var plain:Bool{length==0 && angle==0}
    init(_ x:Double,_ length:Int=0,_ angle:Int=0){number=x;self.length=length;self.angle=angle}
    var unit:String{
        func symbol(_ s:String,_ power:Int)->String{
            switch power{case 0:return "";case 1:return s;case 2:return s+"²";case 3:return s+"³";default:return s+"^"+String(power)}
        }
        return [symbol("mm",length),symbol("°",angle)].filter{!$0.isEmpty}.joined(separator:"·")
    }
    private func same(_ other:Self)throws->Self{
        if plain{return other}
        if other.plain || (length==other.length && angle==other.angle){return self}
        throw StatusError("单位不匹配，无法混合计算 "+unit+" 和 "+other.unit+"。")
    }
    func checked()throws->Self{
        guard number.isFinite,abs(length)<=16,abs(angle)<=16 else{throw StatusError("结果超出可计算范围。")}
        return self
    }
    private func with(_ value:Double)->Self{Self(value,length,angle)}
    func apply(_ op:String,_ b:Self)throws->Self {
        let x=number,y=b.number
        switch op{
        case "+","-":return try same(b).with(op=="+" ? x+y:x-y).checked()
        case "*":return try Self(x*y,length+b.length,angle+b.angle).checked()
        case "/":
            guard y != 0 else{throw StatusError("除数不能为零。")}
            return try Self(x/y,length-b.length,angle-b.angle).checked()
        case "^":
            guard b.plain,abs(y)<=1000,
                  plain || ((Double(length)*y).rounded()==Double(length)*y && (Double(angle)*y).rounded()==Double(angle)*y) else{
                throw StatusError("指数与底数的单位不兼容。")
            }
            return try Self(pow(x,y),Int(Double(length)*y),Int(Double(angle)*y)).checked()
        default:
            _=try same(b)
            let matches:Bool
            switch op {
            case ">":matches=x>y
            case "<":matches=x<y
            case ">=":matches=x>=y
            case "<=":matches=x<=y
            case "=","==":matches=x==y
            case "!=","<>":matches=x != y
            default:throw StatusError("不支持运算符 "+op)
            }
            return Self(matches ? 1:0)
        }
    }
    static func function(_ name:String,_ inputs:[Self])throws->Self{
        guard let first=inputs.first else{throw StatusError(name+" 需要参数。")}
        if name=="max" || name=="min" {
            var value=first
            for x in inputs.dropFirst(){value=try value.same(x).with(name=="min" ? min(value.number,x.number):max(value.number,x.number))}
            return value
        }
        guard inputs.count==1 else{throw StatusError(name+" 只接受一个参数。")}
        let x=first.number
        switch name{
        case "abs":return first.with(abs(x))
        case "int":return first.with(floor(x))
        case "fix":return first.with(x.rounded(.towardZero))
        case "round":return first.with(x.rounded())
        case "sqrt","sqr":
            guard x>=0 else{throw StatusError("不能对负数开平方。")}
            return try first.apply("^",Self(0.5))
        case "sin","cos","tan":
            guard first.plain || (first.angle==1 && first.length==0) else{throw StatusError("三角函数需要角度。")}
            let a=x*Double.pi/180
            if name=="tan",abs(cos(a))<1e-13{throw StatusError("该角度的正切无定义。")}
            return try Self(name=="sin" ? sin(a):name=="cos" ? cos(a):tan(a)).checked()
        default:break
        }
        guard first.plain else{throw StatusError(name+" 需要无单位的数值。")}
        switch name{
        case "asin","acos","atan","atn":
            let a=name=="asin" ? asin(x):name=="acos" ? acos(x):atan(x)
            return try Self(a*180/Double.pi,0,1).checked()
        case "log","ln":return try Self(log(x)).checked()
        case "exp":return try Self(exp(x)).checked()
        default:throw StatusError("未知函数 "+name)
        }
    }
}

struct EquationParser {
    typealias Value=EquationValue
    private var input:[Character]
    private var index=0
    private var work=0
    private let reference:(String)throws->Value
    init(_ text:String,reference:@escaping (String)throws->Value)throws{
        guard text.utf8.count<=2048 else{throw StatusError("方程式过长。")}
        input=Array(Self.normalized(text))
        self.reference=reference
    }
    static func normalized(_ raw:String)->String{
        let substitutions:[Character:Character]=["“":"\"","”":"\"","＂":"\"","×":"*","÷":"/","−":"-","＝":"=","，":",","（":"(","）":")","＋":"+"]
        return String(raw.map{substitutions[$0] ?? $0})
    }
    private var tip:Character?{index<input.count ? input[index]:nil}
    private mutating func white(){while tip?.isWhitespace==true{index+=1}}
    private mutating func accept(_ c:Character)->Bool{
        white()
        if tip==c{index+=1;return true}
        return false
    }
    private func issue(_ message:String)->StatusError{StatusError("第 \(index+1) 个字符　"+message)}
    private mutating func identifier()->String{
        let start=index
        while let c=tip,c.isLetter || c.isNumber || c=="_" || c=="@" || c=="°"{index+=1}
        return String(input[start..<index])
    }
    mutating func evaluate()throws->Value{
        _=accept("=")
        let result=try expression(0,0,true)
        white();guard index==input.count else{throw issue("无法识别剩余内容。")}
        return try result.checked()
    }
    private static let precedence=["=":1,"==":1,"!=":1,"<>":1,"<":1,">":1,">=":1,"<=":1,"+":2,"-":2,"*":3,"/":3,"^":5]
    private mutating func expression(_ level:Int,_ depth:Int,_ active:Bool)throws->Value{
        work+=1
        guard depth<=48,work<=400 else{throw issue("嵌套或运算次数过多。")}
        var result=try atom(depth,active)
        while true{
            white();guard let c=tip else{break}
            var op=String(c)
            if index+1<input.count,Self.precedence[op+String(input[index+1])] != nil{op+=String(input[index+1])}
            guard let rank=Self.precedence[op],rank>=level else{break}
            index+=op.count
            let rhs=try expression(op=="^" ? rank:rank+1,depth+1,active)
            if active{result=try result.apply(op,rhs)}
        }
        return result
    }
    private mutating func atom(_ depth:Int,_ active:Bool)throws->Value{
        white()
        guard let c=tip else{throw issue("缺少数值、尺寸或变量。")}
        if c=="+" || c=="-"{
            index+=1
            var v=try expression(4,depth+1,active)
            if c=="-"{v.number = -v.number}
            return v
        }
        if accept("("){
            let item=try expression(0,depth+1,active)
            guard accept(")") else{throw issue("缺少右括号。")}
            return item
        }
        if accept("\""){
            let start=index
            while let a=tip,a != "\""{index+=1}
            guard index<input.count,index>start else{throw issue("请检查名称与双引号。")}
            let name=String(input[start..<index]);index+=1
            return active ? try reference(name):Value(0)
        }
        if c.isNumber || c=="."{
            let start=index
            while let a=tip,a.isNumber || a=="."{index+=1}
            if tip=="e" || tip=="E"{
                index+=1
                if tip=="+" || tip=="-"{index+=1}
                while tip?.isNumber==true{index+=1}
            }
            guard let n=Double(String(input[start..<index])),n.isFinite else{throw issue("数字格式无效。")}
            white()
            let unit=identifier().lowercased()
            switch unit{
            case "":return Value(n)
            case "mm","毫米":return Value(n,1)
            case "cm","厘米":return try Value(n*10,1).checked()
            case "m","米":return try Value(n*1000,1).checked()
            case "in","inch","英寸":return try Value(n*25.4,1).checked()
            case "ft":return try Value(n*304.8,1).checked()
            case "deg","°","度":return Value(n,0,1)
            case "rad":return try Value(n*180/Double.pi,0,1).checked()
            default:throw issue("未知单位 "+unit)
            }
        }
        let key=identifier()
        guard !key.isEmpty else{throw issue("请输入数值、尺寸或变量。")}
        let function=key.lowercased()
        if function=="pi" || function=="π"{return Value(.pi)}
        if !accept("("){return active ? try reference(key):Value(0)}
        if function=="if" || function=="iif"{
            let condition=try expression(0,depth+1,active)
            guard accept(",") else{throw issue("条件后需要逗号。")}
            let a=try expression(0,depth+1,active && condition.number != 0)
            guard accept(",") else{throw issue("需要指定条件不成立时的值。")}
            let b=try expression(0,depth+1,active && condition.number==0)
            guard accept(")") else{throw issue("条件表达式缺少右括号。")}
            return condition.number==0 ? b:a
        }
        var args=[Value]()
        repeat{args.append(try expression(0,depth+1,active))}while accept(",")
        guard accept(")") else{throw issue("函数缺少右括号。")}
        return active ? try Value.function(function,args):Value(0)
    }
}
