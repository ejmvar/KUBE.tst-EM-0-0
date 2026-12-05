---
title: "Serve and Funnel | Tailscale Explained"
source: "https://www.youtube.com/watch?v=MpxmfpCl20c"
author:
  - "[[Tailscale]]"
published: 2023-11-09
created: 2026-11-27
description: "At Tailscale, we're always adding new features and solving real problems for developers and infrastructure folks alike. In our \"Tailscale Explained\" series we show you all you need to know to get star"
tags:
  - "clippings"
---
![](https://www.youtube.com/watch?v=MpxmfpCl20c)

At Tailscale, we're always adding new features and solving real problems for developers and infrastructure folks alike. In our "Tailscale Explained" series we show you all you need to know to get started on a particular area or feature of Tailscale.  
  
In today's video we cover off Tailscale Serve and Tailscale Funnel. We also discuss some of the CLI changes in the v1.52 release.  
  
https://tailscale.com/kb/1242/tailscale-serve/  
https://tailscale.com/kb/1313/serve-examples/  
  
Personal accounts are always free on Tailscale and can include up to 3 users and 100 devices. Get started today at https://tailscale.com/yt

## Transcript

**0:00** · there have been plenty of times where I've had something on my local laptop that I've thought I wish I could just share it with that person on the other side of this room without sending them a file over the Internet or an email with a zip file or something like that well using tail scale serve that's exactly what we can do I can share something a service or a file path or folder or something on my local computer with anybody else on my tailet now that's

**0:26** · pretty cool but take it to another level and think well if I'm on a client meeting or something like that reviewing a website design or something like that with somebody who's not in the same tailet as me wouldn't it be cool if I could temporarily share these assets over the public internet well that's exactly what tail scale funnel does so serve is local anybody on your tailet

**0:47** · and funnel shares things over the internet in today's video I'm going to go through a couple of basics of the tail scale serve uh CLI interface as well as showing you how it integrates with our Visual Studio code extension so let's make a start with tail scale serve this lets you share a path on your file system or a service running on your box with anybody on your tail net it's

**1:11** · it's contained privately within just your tail net so let's take a quick look at what we've got here in this directory here sltm uh serve demo I have a little file called hello. text and literally all it says is hello. world now you could

**1:27** · obviously extrapolate and think about what if this was a real website but let's pretend it is for today let's do tail scale serve and then all I need to do is pass in the file path or the folder path that I want to share you can think of this kind of like the python HTTP web server now if I come over to

**1:46** · this tab behind us and refresh the page you can see that I've got a file listing of that directory and if I click on hello. text it takes me immediately to hello. world I'm sure you can think of plenty of use cases where sharing a file listed of an entire directory with any other device on your tailet which could include your phone it could include a

**2:06** · coworker whatever I'm sure you could think of plenty of cases where that would be useful so one of the changes we made in version. 52 to how the command line interface works is we now run tail scale serve in foreground by default putting it in the background is nice and easy so you can see if I just run tail scale serve right here this command this set of commands is now running in the foreground I can't do anything else with my terminal right until I do a control C to exit that now if I did a a serve D-

**2:36** · BG that puts the same command in the background so if I wanted to have a quick look and see what's going on I can do tail scale serve status and this shows me what's going on here now if there's a situation where you think to yourself right I want to stop that we can now do tail scale serve reset and

**2:54** · again we'll just check the status and there is now no serve config going on so those are the basics of tail scale serve similar Concepts apply to tail scale funnel in the command line as well but I wanted to show you how to use funnel as part of the vs code extension we released in October so let's jump into that well over here I've got a a static website now this is built using an 11t

**3:15** · framework a static site generator framework and all I'm going to do here is do an mpm Run start so this is just running uh node package manager which builds the static website and then serves it on Local Host at80 and I'm going to show you that here so Local Host 880 I have a website running through node nothing too clever there

**3:36** · but this is where the tail scale extension starts to get really interesting so we've got this thing shared on our local computer but we want to share it across the internet next so Port 80 was started by node would you like to share this over the internet using funnel and this is where it gets really cool so if I click on copy URL and then go here we can see that this is now available on the public internet using this URL so I'm on 5G

**4:05** · here on my phone picture yourself being in an important business meeting where you're trying to do like a a Content review or something like that you know um and you want to bring this up you want to show this to your client but you only want to put it on the internet temporarily well that's exactly what funnel is for and over here you can see that I'm I'm on 5G up in the corner so it can't possibly be served over over the the local network in this house and and there we go I mean I've I've got my ao.

**4:31** · Pangolin tailet you know URL that's there and I can go in and look at my blog and check out that I think oh I wish I wish I could just change one little thing about it maybe I could change the title of a day at the zoo so let's go and do that I'll just I'll leave my phone up in the corner as I do that and look at the posts section a day at the let's say

**4:56** · aquarium don't know why a pangin would be at the aquarium but there you go you can see the site rebuilding in real time and you saw my phone over the public internet also update in real time with that change so you might be wondering how tail scale funnel Works under the hood when you turn it on for the first time we create a public DNS record which is a combination of your tailet name in my case Pango hyen Linn

**5:20** · and your machine name in my case that's AO so you end up with a a public facing URL now when someone visits that URL they actually hit the tail scale relay servers those relay servers then forward that traffic over TCP to your tail scale node at which point your tail scale node itself terminates the TLs traffic this therefore guarantees that all of the traffic traversing any tail scale infrastructure is encrypted and we can't

**5:49** · read any of it these relay nodes don't have direct access to your nodes the only purpose they can serve is to send TCP traffic in or out of the nodes which is controlled by the tail scale client itself as to whether those requests get accepted or rejected and so that's just scratching the surface of the power of tail scale serve and funnel put together

**6:10** · and let us know what you're doing with these tools in the comments down below maybe you're sharing a game server with your friends or doing something even more interesting would love to hear from you and until next time I've been Alex from tailscale