import re, sys, collections
s = open(sys.argv[1]).read(); print('DRC violations', s.count('<item>'), dict(collections.Counter(re.findall(r"<category>'?([^<']+)'?</category>", s))))
