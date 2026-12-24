import json,sys
dog=sys.argv[1]; ov=dict(x.split('=') for x in sys.argv[2:]); c=lambda k:f'{dog}_{k}_{ov.get(k,"9003")}'
p={"idle":{"kind":"loop","clips":[c('idle')],"len":[60,112]},"walk":{"kind":"loop","clips":[c('walk')],"len":[16,40]},"run":{"kind":"loop","clips":[c('run')],"len":[10,30]},
"dragged":{"kind":"loop","clips":[c('dragged')],"len":[24,60]},"falling":{"kind":"loop","clips":[c('falling')],"len":[14,40]},
"jump":{"kind":"there-and-back","clips":[c('jump')],"thr":7,"hold":2},"cute":{"kind":"there-and-back","clips":[c('cute')],"hold":14},
"wave":{"kind":"middle","clips":[c('sit'),c('wave')],"len":[40,90]},"review":{"kind":"middle","clips":[c('toreview'),c('review')],"len":[84,118]},
"expectant":{"kind":"middle","clips":[c('toexpectant'),c('expectant')],"len":[30,56],"step":2}}
if 'swing' in ov: p['wave']['swing']=[int(x) for x in ov['swing'].split('-')]
json.dump(p,open(f'./work/{dog}.pick.json','w'))
